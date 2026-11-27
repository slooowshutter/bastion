//! Acceptance tests of card E1302: the Postgres driver of the database
//! browser (CONTRACTS-13.md 3.3 to 3.11), through a whole engine, on a real
//! PostgreSQL that the test starts in a temp folder (section 6).
//!
//! One server for the file (and one with TLS for the TLS test), started by
//! the first test that needs it and stopped when the last one that holds
//! it ends, also when a test fails. Each test has its own database. Every
//! value here is made up; no test reaches a database outside its temp
//! folder, and none reads an env file of the owner.

mod common;

use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::{Arc, Mutex, PoisonError, Weak};
use std::time::{Duration, Instant};

use common::engine_world::EngineWorld;
use common::write;
use pitwall_core::limits::{
    DATA_CELL_FULL_MAX_BYTES, DATA_CELL_MAX_BYTES, DATA_PAGE_ROWS, DATA_QUERY_ROWS_MAX, DATA_QUERY_TIMEOUT, DATA_RESULT_BYTES,
};
use pitwall_protocol::ids::new_id;
use pitwall_protocol::pb;
use pitwall_protocol::pb::command::Body;
use pitwall_protocol::pb::command_result::Result as Outcome;
use pitwall_protocol::pb::{DataFilterOp, DataObjectKind, ErrorCode};
use pitwall_term::registry::Upper;
use prost::Message;
use tokio_postgres::{Client, NoTls, SimpleQueryMessage};

/// The password of the role `app` (made up).
const APP_PASSWORD: &str = "made-up-right";

// ------------------------------------------------------------ the server

/// A PostgreSQL in a temp folder, its socket there too, stopped on drop.
struct Server {
    dir: tempfile::TempDir,
    bin: PathBuf,
    port: u16,
}

/// The servers of the file.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Kind {
    /// A Unix socket only.
    Plain,
    /// Also `127.0.0.1` with `ssl=on` and a self-signed certificate,
    /// `hostssl` only.
    Tls,
    /// Also `127.0.0.1` with `ssl=on`, but only a TLS 1.2 cipher with RSA
    /// key exchange, which `rustls` does not offer: every handshake fails.
    /// `host` takes TCP with or without TLS.
    BrokenTls,
}

static PLAIN: Mutex<Weak<Server>> = Mutex::new(Weak::new());
static WITH_TLS: Mutex<Weak<Server>> = Mutex::new(Weak::new());
static BROKEN_TLS: Mutex<Weak<Server>> = Mutex::new(Weak::new());
/// `CREATE DATABASE` one at a time: each copies `template1`.
static CREATING: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

/// The server of the file, started now when no test holds it.
async fn server(kind: Kind) -> Arc<Server> {
    tokio::task::spawn_blocking(move || {
        let slot = match kind {
            Kind::Plain => &PLAIN,
            Kind::Tls => &WITH_TLS,
            Kind::BrokenTls => &BROKEN_TLS,
        };
        let mut shared = slot.lock().unwrap_or_else(PoisonError::into_inner);
        if let Some(server) = shared.upgrade() {
            return server;
        }
        let server = Arc::new(Server::start(kind));
        *shared = Arc::downgrade(&server);
        server
    })
    .await
    .expect("the server starts")
}

impl Server {
    /// `initdb`, then `pg_ctl start` as `kind` says. The role `app` logs in
    /// with a password (SCRAM); `postgres` is trusted on the socket.
    fn start(kind: Kind) -> Server {
        // On `PATH`, else Homebrew's (section 6).
        let bin = std::env::var_os("PATH")
            .iter()
            .flat_map(|path| std::env::split_paths(path).collect::<Vec<_>>())
            .chain([PathBuf::from("/opt/homebrew/opt/postgresql@16/bin")])
            .find(|folder| folder.join("initdb").is_file() && folder.join("pg_ctl").is_file())
            .expect("install PostgreSQL 16: brew install postgresql@16");
        let dir = tempfile::Builder::new().prefix("pg").tempdir_in("/tmp").expect("a temp folder");
        let port = std::net::TcpListener::bind("127.0.0.1:0")
            .and_then(|listener| listener.local_addr())
            .expect("a free port")
            .port();
        let server = Server { dir, bin, port };
        let data = server.data();
        server.run(
            "initdb",
            &[
                "-D",
                &data,
                "-U",
                "postgres",
                "-A",
                "trust",
                "-E",
                "UTF8",
                "--locale=C",
                "--no-sync",
            ],
        );
        let folder = server.socket();
        let mut settings = format!("unix_socket_directories = '{folder}'\nport = {port}\nfsync = off\nautovacuum = off\n");
        let hba = if kind != Kind::Plain {
            let (key, certificate) = (format!("{folder}/server.key"), format!("{folder}/server.crt"));
            let made = Command::new("/usr/bin/openssl")
                .args([
                    "req",
                    "-x509",
                    "-newkey",
                    "rsa:2048",
                    "-nodes",
                    "-days",
                    "2",
                    "-subj",
                    "/CN=localhost",
                ])
                .args([
                    "-addext",
                    "subjectAltName=DNS:localhost,IP:127.0.0.1",
                    "-keyout",
                    &key,
                    "-out",
                    &certificate,
                ])
                .output()
                .expect("/usr/bin/openssl runs");
            assert!(made.status.success(), "openssl: {}", String::from_utf8_lossy(&made.stderr));
            std::fs::set_permissions(&key, std::fs::Permissions::from_mode(0o600)).expect("the key's mode");
            settings.push_str(&format!(
                "listen_addresses = '127.0.0.1'\nssl = on\nssl_cert_file = '{certificate}'\nssl_key_file = '{key}'\n"
            ));
            if kind == Kind::BrokenTls {
                settings.push_str("ssl_max_protocol_version = 'TLSv1.2'\nssl_ciphers = 'AES256-GCM-SHA384'\n");
                "local all all trust\nhost all all 127.0.0.1/32 scram-sha-256\n"
            } else {
                "local all all trust\nhostssl all all 127.0.0.1/32 scram-sha-256\n"
            }
        } else {
            settings.push_str("listen_addresses = ''\n");
            "local all app scram-sha-256\nlocal all all trust\n"
        };
        std::fs::write(Path::new(&data).join("pg_hba.conf"), hba).expect("pg_hba.conf");
        let config = Path::new(&data).join("postgresql.conf");
        let text = std::fs::read_to_string(&config).expect("postgresql.conf");
        std::fs::write(&config, format!("{text}\n{settings}")).expect("postgresql.conf");
        let log = format!("{folder}/log");
        server.run("pg_ctl", &["-D", &data, "-l", &log, "-w", "-t", "60", "start"]);
        let port = port.to_string();
        let role = format!("CREATE ROLE app LOGIN PASSWORD '{APP_PASSWORD}'");
        server.run(
            "psql",
            &[
                "-h",
                &folder,
                "-p",
                &port,
                "-U",
                "postgres",
                "-d",
                "postgres",
                "-v",
                "ON_ERROR_STOP=1",
                "-c",
                &role,
            ],
        );
        server
    }

    fn data(&self) -> String {
        format!("{}/data", self.socket())
    }

    /// The socket's folder.
    fn socket(&self) -> String {
        self.dir.path().display().to_string()
    }

    fn run(&self, tool: &str, args: &[&str]) {
        let output = Command::new(self.bin.join(tool))
            .args(args)
            .output()
            .expect("a tool of postgres runs");
        assert!(output.status.success(), "{tool}: {}", String::from_utf8_lossy(&output.stderr));
    }

    /// The superuser on the socket, for the setup and the checks.
    async fn admin(&self, database: &str) -> Client {
        let mut config = tokio_postgres::Config::new();
        config.host_path(self.dir.path()).port(self.port).user("postgres").dbname(database);
        let (client, connection) = config.connect(NoTls).await.expect("the admin connects");
        tokio::spawn(async move {
            if let Err(error) = connection.await {
                eprintln!("the admin connection: {error}");
            }
        });
        client
    }

    /// A new database made by `setup`.
    async fn database(&self, setup: &str) -> String {
        self.database_with("", setup).await
    }

    /// A new database with the `options` of `CREATE DATABASE`, made by
    /// `setup`.
    async fn database_with(&self, options: &str, setup: &str) -> String {
        let name = format!("t_{}", &new_id().replace('-', "")[..16]);
        {
            let _one = CREATING.lock().await;
            let admin = self.admin("postgres").await;
            admin
                .batch_execute(&format!("CREATE DATABASE {name} {options}"))
                .await
                .expect("a database");
        }
        if !setup.is_empty() {
            self.admin(&name).await.batch_execute(setup).await.expect("the setup");
        }
        name
    }

    /// An address on the socket.
    fn url(&self, login: &str, database: &str, parameters: &str) -> String {
        format!(
            "postgresql://{login}@/{database}?host={}&port={}{parameters}",
            self.socket(),
            self.port
        )
    }

    /// An address on `127.0.0.1` as `app`.
    fn tcp_url(&self, database: &str, parameters: &str) -> String {
        format!("postgresql://app:{APP_PASSWORD}@127.0.0.1:{}/{database}?{parameters}", self.port)
    }
}

impl Drop for Server {
    fn drop(&mut self) {
        let data = self.data();
        match Command::new(self.bin.join("pg_ctl"))
            .args(["-D", &data, "-m", "immediate", "-w", "stop"])
            .output()
        {
            Ok(output) if !output.status.success() => eprintln!("pg_ctl stop: {}", String::from_utf8_lossy(&output.stderr)),
            Ok(_) => {}
            Err(error) => eprintln!("pg_ctl stop: {error}"),
        }
    }
}

/// The first cell of the first row of `sql`.
async fn one(client: &Client, sql: &str) -> String {
    let messages = client.simple_query(sql).await.expect("the admin's query");
    messages
        .iter()
        .find_map(|message| match message {
            SimpleQueryMessage::Row(row) => Some(row.get(0).unwrap_or("NULL").to_string()),
            _ => None,
        })
        .expect("a row")
}

/// The sessions of the engine on `database`.
async fn sessions_on(admin: &Client, database: &str) -> String {
    one(
        admin,
        &format!("SELECT count(*) FROM pg_stat_activity WHERE application_name = 'bastion' AND datname = '{database}'"),
    )
    .await
}

/// Waits until `sql` of the admin gives `expected`.
async fn wait_for(admin: &Client, sql: &str, expected: &str) {
    let deadline = Instant::now() + Duration::from_secs(30);
    loop {
        let now = one(admin, sql).await;
        if now == expected {
            return;
        }
        assert!(Instant::now() < deadline, "{sql}: {now}, not {expected}");
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
}

// ------------------------------------------------------------ the engine

/// A workspace with one Postgres connection, as the app sees it.
struct Db<'w> {
    w: &'w EngineWorld,
    workspace_id: String,
    connection_id: String,
    address: String,
    folder: PathBuf,
}

/// A plain folder `home/Code/<name>` whose `.env` names `url`, opened in
/// the engine, and its one connection.
async fn browse<'w>(w: &'w EngineWorld, name: &str, url: &str) -> Db<'w> {
    let folder = w.top.join("home/Code").join(name);
    write(&folder.join(".env"), &format!("DATABASE_URL={url}\n"));
    let project = w.open(&folder).await;
    let workspace_id = w.only_workspace(&project.project_id).workspace_id;
    let list = match w
        .run(Body::ListDataConnections(pb::ListDataConnections {
            workspace_id: workspace_id.clone(),
        }))
        .await
    {
        Ok(Outcome::DataConnections(list)) => list,
        other => panic!("list_data_connections: {other:?}"),
    };
    let [connection] = list.connections.as_slice() else {
        panic!("not one connection: {list:?}");
    };
    Db {
        w,
        workspace_id,
        connection_id: connection.connection_id.clone(),
        address: connection.address.clone(),
        folder,
    }
}

fn data_result(outcome: Result<Outcome, pb::Error>) -> Result<pb::DataResult, pb::Error> {
    outcome.map(|outcome| match outcome {
        Outcome::DataResult(result) => result,
        other => panic!("not data_result: {other:?}"),
    })
}

impl Db<'_> {
    async fn schema(&self, refresh: bool) -> Result<pb::DataSchema, pb::Error> {
        let body = Body::ReadDataSchema(pb::ReadDataSchema {
            workspace_id: self.workspace_id.clone(),
            connection_id: self.connection_id.clone(),
            refresh,
        });
        self.w.run(body).await.map(|outcome| match outcome {
            Outcome::DataSchema(schema) => schema,
            other => panic!("not data_schema: {other:?}"),
        })
    }

    async fn structure(&self, name: &str) -> Result<pb::DataStructure, pb::Error> {
        let body = Body::ReadDataStructure(pb::ReadDataStructure {
            workspace_id: self.workspace_id.clone(),
            connection_id: self.connection_id.clone(),
            namespace: "public".into(),
            name: name.into(),
        });
        self.w.run(body).await.map(|outcome| match outcome {
            Outcome::DataStructure(structure) => structure,
            other => panic!("not data_structure: {other:?}"),
        })
    }

    /// A first page of `public.<name>`, to change.
    fn page(&self, name: &str) -> pb::ReadDataRows {
        pb::ReadDataRows {
            workspace_id: self.workspace_id.clone(),
            connection_id: self.connection_id.clone(),
            run_id: new_id(),
            namespace: "public".into(),
            name: name.into(),
            ..Default::default()
        }
    }

    async fn rows(&self, read: pb::ReadDataRows) -> Result<pb::DataResult, pb::Error> {
        data_result(self.w.run(Body::ReadDataRows(read)).await)
    }

    /// The rows of `public.<name>` with `filters`, as their first cell.
    async fn filtered(&self, name: &str, filters: &[(&str, DataFilterOp, &str)]) -> Vec<String> {
        let mut read = self.page(name);
        read.filters = filters
            .iter()
            .map(|(column, op, value)| pb::DataFilter {
                column: (*column).into(),
                op: *op as i32,
                value: (*value).into(),
            })
            .collect();
        let result = self.rows(read).await.expect("rows");
        assert_eq!(result.error, None, "{filters:?}");
        column(&result, 0)
    }

    fn query_command(&self, run_id: &str, sql: &str) -> pb::Command {
        pb::Command {
            command_id: new_id(),
            body: Some(Body::RunDataQuery(pb::RunDataQuery {
                workspace_id: self.workspace_id.clone(),
                connection_id: self.connection_id.clone(),
                run_id: run_id.into(),
                sql: sql.into(),
            })),
        }
    }

    async fn query(&self, sql: &str) -> Result<pb::DataResult, pb::Error> {
        let command = self.query_command(&new_id(), sql);
        data_result(self.w.run(command.body.expect("a body")).await)
    }

    async fn cell(&self, name: &str, column: &str, key: &[&str]) -> Result<pb::DataResult, pb::Error> {
        let body = Body::ReadDataCell(pb::ReadDataCell {
            workspace_id: self.workspace_id.clone(),
            connection_id: self.connection_id.clone(),
            run_id: new_id(),
            namespace: "public".into(),
            name: name.into(),
            column: column.into(),
            key: key.iter().map(|value| value.to_string()).collect(),
        });
        data_result(self.w.run(body).await)
    }
}

/// The texts of a column of a result.
fn column(result: &pb::DataResult, index: usize) -> Vec<String> {
    result.rows.iter().map(|row| row.cells[index].text.clone()).collect()
}

fn ids(range: std::ops::RangeInclusive<usize>) -> Vec<String> {
    range.map(|id| id.to_string()).collect()
}

fn object<'s>(schema: &'s pb::DataSchema, namespace: &str, name: &str) -> &'s pb::DataObject {
    schema
        .namespaces
        .iter()
        .find(|kept| kept.name == namespace)
        .and_then(|kept| kept.objects.iter().find(|object| object.name == name))
        .unwrap_or_else(|| panic!("no {namespace}.{name}"))
}

fn statement_error(result: &pb::DataResult) -> &pb::DataQueryError {
    result.error.as_ref().unwrap_or_else(|| panic!("no statement error: {result:?}"))
}

// ---------------------------------------------------------- 3.5 schema

const SCHEMA: &str = "
    CREATE SCHEMA zeta; CREATE SCHEMA alpha;
    CREATE TYPE mood AS ENUM ('sad', 'ok', 'happy');
    CREATE TYPE alpha.size AS ENUM ('s', 'm');
    CREATE TABLE users (id bigint PRIMARY KEY, name text NOT NULL DEFAULT 'anon', old int, feeling mood, at timestamptz DEFAULT now());
    ALTER TABLE users DROP COLUMN old;
    COMMENT ON TABLE users IS 'The people';
    COMMENT ON COLUMN users.name IS 'Their name';
    INSERT INTO users (id) SELECT g FROM generate_series(1, 50) g;
    CREATE TABLE pairs (a int, b int, note text, PRIMARY KEY (b, a));
    CREATE VIEW named AS SELECT id, name FROM users;
    CREATE MATERIALIZED VIEW counted AS SELECT count(*) AS n FROM users;
    CREATE TABLE events (id int, at date NOT NULL) PARTITION BY RANGE (at);
    CREATE TABLE events_2026 PARTITION OF events FOR VALUES FROM ('2026-01-01') TO ('2027-01-01');
    CREATE TABLE alpha.things (x int);
    CREATE TABLE zeta.things (y int);
";

#[tokio::test(flavor = "multi_thread")]
async fn e1302_the_schema_of_a_database() {
    let server = server(Kind::Plain).await;
    let database = server.database(SCHEMA).await;
    // A temporary table makes `pg_temp_N` and `pg_toast_temp_N`.
    let admin = server.admin(&database).await;
    admin
        .batch_execute("CREATE TEMP TABLE scratch (x int)")
        .await
        .expect("a temp table");
    let w = EngineWorld::new("exit 1").await;
    let db = browse(&w, "shop", &server.url("postgres", &database, "")).await;

    let schema = db.schema(false).await.expect("the schema");
    let version = one(&admin, "SHOW server_version").await;
    assert_eq!(schema.server, format!("PostgreSQL {version}"));
    assert!(!schema.cut);
    let namespaces: Vec<&str> = schema.namespaces.iter().map(|n| n.name.as_str()).collect();
    assert_eq!(namespaces, ["public", "alpha", "zeta"]);
    let public = &schema.namespaces[0];
    let objects: Vec<(&str, i32)> = public.objects.iter().map(|o| (o.name.as_str(), o.kind)).collect();
    assert_eq!(
        objects,
        [
            ("counted", DataObjectKind::MaterializedView as i32),
            ("events", DataObjectKind::Table as i32),
            ("named", DataObjectKind::View as i32),
            ("pairs", DataObjectKind::Table as i32),
            ("users", DataObjectKind::Table as i32),
        ]
    );
    let users = object(&schema, "public", "users");
    assert_eq!(
        (users.comment.as_str(), users.has_estimate, users.row_estimate),
        ("The people", false, 0)
    );
    let columns: Vec<(&str, &str, bool, &str, u32, &str)> = users
        .columns
        .iter()
        .map(|c| {
            (
                c.name.as_str(),
                c.r#type.as_str(),
                c.nullable,
                c.default_value.as_str(),
                c.key_position,
                c.comment.as_str(),
            )
        })
        .collect();
    assert_eq!(
        columns,
        [
            ("id", "bigint", false, "", 1, ""),
            ("name", "text", false, "'anon'::text", 0, "Their name"),
            ("feeling", "mood", true, "", 0, ""),
            ("at", "timestamp with time zone", true, "now()", 0, ""),
        ]
    );
    let keys: Vec<(&str, u32)> = object(&schema, "public", "pairs")
        .columns
        .iter()
        .map(|c| (c.name.as_str(), c.key_position))
        .collect();
    assert_eq!(keys, [("a", 2), ("b", 1), ("note", 0)]);
    assert_eq!(object(&schema, "public", "named").columns.len(), 2);
    let enums: Vec<(&str, Vec<&str>)> = public
        .enums
        .iter()
        .map(|e| (e.name.as_str(), e.labels.iter().map(String::as_str).collect()))
        .collect();
    assert_eq!(enums, [("mood", vec!["sad", "ok", "happy"])]);
    assert_eq!(schema.namespaces[1].enums[0].labels, ["s", "m"]);
    assert_eq!(object(&schema, "alpha", "things").columns[0].name, "x");
    assert_eq!(object(&schema, "zeta", "things").columns[0].name, "y");

    // After ANALYZE, the estimate; a kept schema does not see it.
    admin.batch_execute("ANALYZE users").await.expect("analyze");
    assert!(!object(&db.schema(false).await.expect("kept"), "public", "users").has_estimate);
    let fresh = db.schema(true).await.expect("refreshed");
    let users = object(&fresh, "public", "users");
    assert_eq!((users.has_estimate, users.row_estimate), (true, 50));
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1302_a_kept_schema_answers_with_no_query_until_refresh() {
    let server = server(Kind::Plain).await;
    let database = server.database("CREATE TABLE stays (x int); CREATE TABLE leaves (y int);").await;
    let admin = server.admin(&database).await;
    let w = EngineWorld::new("exit 1").await;
    let db = browse(&w, "shop", &server.url("postgres", &database, "")).await;
    // No session before the owner opens the connection (owner's rule 2).
    assert_eq!(sessions_on(&admin, &database).await, "0");
    let names = |schema: &pb::DataSchema| -> Vec<String> { schema.namespaces[0].objects.iter().map(|o| o.name.clone()).collect() };
    assert_eq!(names(&db.schema(false).await.expect("the schema")), ["leaves", "stays"]);
    admin.batch_execute("DROP TABLE leaves").await.expect("drop");
    assert_eq!(names(&db.schema(false).await.expect("kept")), ["leaves", "stays"]);
    assert_eq!(names(&db.schema(true).await.expect("refreshed")), ["stays"]);
    // A table that is gone from the database since: `NOT_FOUND`.
    admin.batch_execute("CREATE TABLE late (z int)").await.expect("create");
    db.schema(true).await.expect("refreshed");
    admin.batch_execute("DROP TABLE late").await.expect("drop");
    let error = db.structure("late").await.expect_err("gone");
    assert_eq!(
        (error.code, error.message.as_str()),
        (ErrorCode::NotFound as i32, "No table public.late. Refresh the schema.")
    );
    w.registry.shutdown().await;
}

// ------------------------------------------------------- 3.6 structure

#[tokio::test(flavor = "multi_thread")]
async fn e1302_the_structure_of_a_table_and_of_a_view() {
    let server = server(Kind::Plain).await;
    let database = server
        .database(
            "CREATE TABLE teams (id int PRIMARY KEY, name text CONSTRAINT teams_name_key UNIQUE);
             CREATE TABLE members (id int PRIMARY KEY, team int REFERENCES teams (id) ON UPDATE SET NULL ON DELETE CASCADE,
                 age int CONSTRAINT age_ok CHECK (age > 0));
             COMMENT ON TABLE members IS 'Who plays';
             CREATE INDEX members_age ON members (age);
             CREATE FUNCTION stamp() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RETURN NEW; END $$;
             CREATE TRIGGER stamped BEFORE INSERT ON members FOR EACH ROW EXECUTE FUNCTION stamp();
             ALTER TABLE members ENABLE ROW LEVEL SECURITY;
             CREATE POLICY mine ON members FOR SELECT USING (age > 10);
             CREATE VIEW grown AS SELECT id FROM members WHERE age > 17;
             INSERT INTO teams SELECT g, 'team ' || g FROM generate_series(1, 100) g;",
        )
        .await;
    let w = EngineWorld::new("exit 1").await;
    let db = browse(&w, "shop", &server.url("postgres", &database, "")).await;
    db.schema(false).await.expect("the schema");

    let members = db.structure("members").await.expect("members");
    let object = members.object.as_ref().expect("the object");
    assert_eq!(
        (object.name.as_str(), object.comment.as_str(), object.columns.len()),
        ("members", "Who plays", 3)
    );
    assert_eq!(members.primary_key_name, "members_pkey");
    let key = pb::DataForeignKey {
        name: "members_team_fkey".into(),
        from_namespace: "public".into(),
        from_name: "members".into(),
        from_columns: vec!["team".into()],
        to_namespace: "public".into(),
        to_name: "teams".into(),
        to_columns: vec!["id".into()],
        on_update: "SET NULL".into(),
        on_delete: "CASCADE".into(),
    };
    assert_eq!(members.keys_out, std::slice::from_ref(&key));
    assert!(members.keys_in.is_empty());
    let indexes: Vec<(&str, &str, bool, bool)> = members
        .indexes
        .iter()
        .map(|i| (i.name.as_str(), i.definition.as_str(), i.unique, i.primary))
        .collect();
    assert_eq!(
        indexes,
        [
            (
                "members_age",
                "CREATE INDEX members_age ON public.members USING btree (age)",
                false,
                false
            ),
            (
                "members_pkey",
                "CREATE UNIQUE INDEX members_pkey ON public.members USING btree (id)",
                true,
                true
            ),
        ]
    );
    assert_eq!(
        members.checks,
        [pb::DataNamedText {
            name: "age_ok".into(),
            definition: "CHECK ((age > 0))".into()
        }]
    );
    assert_eq!(
        members.triggers,
        [pb::DataNamedText {
            name: "stamped".into(),
            definition: "CREATE TRIGGER stamped BEFORE INSERT ON public.members FOR EACH ROW EXECUTE FUNCTION stamp()".into()
        }]
    );
    assert_eq!((members.row_security, members.row_security_forced), (true, false));
    assert_eq!(
        members.policies,
        [pb::DataPolicy {
            name: "mine".into(),
            permissive: true,
            command: "SELECT".into(),
            roles: vec!["public".into()],
            using: "(age > 10)".into(),
            with_check: String::new(),
        }]
    );
    assert!(members.has_size);
    assert!(members.index_bytes > 0);
    assert!(members.total_bytes >= members.table_bytes + members.index_bytes);
    assert!(members.definition.is_empty());

    let teams = db.structure("teams").await.expect("teams");
    assert_eq!(teams.keys_in, [key]);
    assert!(teams.keys_out.is_empty());
    assert!(teams.indexes.iter().any(|i| i.name == "teams_name_key" && i.unique && !i.primary));
    assert!(teams.table_bytes > 0, "{teams:?}");
    assert!(!teams.row_security);

    let grown = db.structure("grown").await.expect("a view");
    assert_eq!(grown.object.as_ref().map(|o| o.kind), Some(DataObjectKind::View as i32));
    assert!(grown.definition.contains("age > 17"), "{}", grown.definition);
    assert_eq!((grown.has_size, grown.total_bytes, grown.primary_key_name.as_str()), (false, 0, ""));
    assert!(grown.indexes.is_empty() && grown.keys_out.is_empty() && grown.policies.is_empty());

    let missing = db.structure("nope").await.expect_err("not in the schema");
    assert_eq!(
        (missing.code, missing.message.as_str()),
        (ErrorCode::NotFound as i32, "No table public.nope. Refresh the schema.")
    );
    w.registry.shutdown().await;
}

// ------------------------------------------------------------ 3.7 rows

#[tokio::test(flavor = "multi_thread")]
async fn e1302_rows_come_in_pages_in_key_order_with_their_values() {
    let server = server(Kind::Plain).await;
    let database = server
        .database(
            "CREATE TABLE items (id int PRIMARY KEY, name text, grp int, data bytea, big text);
             INSERT INTO items (id, name, grp) SELECT g, 'item ' || g, g % 3 FROM generate_series(450, 1, -1) g;
             UPDATE items SET name = NULL WHERE id = 1;
             UPDATE items SET name = '' WHERE id = 2;
             UPDATE items SET big = repeat('x', 5000), data = '\\xdeadbeef'::bytea WHERE id = 3;
             UPDATE items SET big = repeat('€', 2000) WHERE id = 4;",
        )
        .await;
    let w = EngineWorld::new("exit 1").await;
    let db = browse(&w, "shop", &server.url("postgres", &database, "")).await;
    // No kept schema yet: the table is not known.
    let early = db.rows(db.page("items")).await.expect_err("no schema");
    assert_eq!(
        (early.code, early.message.as_str()),
        (ErrorCode::NotFound as i32, "No table public.items. Refresh the schema.")
    );
    db.schema(false).await.expect("the schema");

    let first = db.rows(db.page("items")).await.expect("the first page");
    assert_eq!(first.error, None);
    let columns: Vec<(&str, &str)> = first.columns.iter().map(|c| (c.name.as_str(), c.r#type.as_str())).collect();
    assert_eq!(
        columns,
        [
            ("id", "integer"),
            ("name", "text"),
            ("grp", "integer"),
            ("data", "bytea"),
            ("big", "text")
        ]
    );
    assert_eq!(column(&first, 0), ids(1..=DATA_PAGE_ROWS));
    assert!(first.more);
    // `NULL` and an empty text differ.
    assert_eq!(
        first.rows[0].cells[1],
        pb::DataCell {
            is_null: true,
            ..Default::default()
        }
    );
    assert_eq!(first.rows[1].cells[1], pb::DataCell::default());
    assert_eq!(first.rows[4].cells[1].text, "item 5");
    // `bytea` as Postgres writes it; long texts cut with their length.
    assert_eq!(first.rows[2].cells[3].text, "\\xdeadbeef");
    let x = &first.rows[2].cells[4];
    assert_eq!((x.text.len(), x.cut, x.bytes), (DATA_CELL_MAX_BYTES, true, 5000));
    let euro = &first.rows[3].cells[4];
    assert_eq!((euro.text.len(), euro.cut, euro.bytes), (4095, true, 6000));
    assert!(euro.text.chars().all(|c| c == '€'));
    assert!(!first.rows[4].cells[4].cut && first.rows[4].cells[4].is_null);

    // The next pages by `offset`.
    let mut read = db.page("items");
    read.offset = 200;
    let second = db.rows(read.clone()).await.expect("the second page");
    assert_eq!((column(&second, 0), second.more), (ids(201..=400), true));
    read.offset = 400;
    read.run_id = new_id();
    let last = db.rows(read).await.expect("the last page");
    assert_eq!((column(&last, 0), last.more), (ids(401..=450), false));

    // A sort, with the key as the tie-break.
    let mut sorted = db.page("items");
    sorted.sort_column = "grp".into();
    sorted.descending = true;
    let by_group = db.rows(sorted).await.expect("sorted");
    assert_eq!(column(&by_group, 0)[..3], ["2", "5", "8"]);
    assert_eq!(column(&by_group, 0)[149], "449");
    assert_eq!((column(&by_group, 2)[149].as_str(), column(&by_group, 2)[150].as_str()), ("2", "1"));
    assert_eq!(column(&by_group, 0)[150], "1");
    let mut ascending = db.page("items");
    ascending.sort_column = "id".into();
    ascending.descending = true;
    assert_eq!(column(&db.rows(ascending).await.expect("by id"), 0)[0], "450");

    // An `offset` that no `bigint` holds: refused before any SQL.
    let mut far = db.page("items");
    far.offset = u64::MAX;
    let error = db.rows(far).await.expect_err("too far");
    assert_eq!(error.code, ErrorCode::InvalidArgument as i32, "{}", error.message);

    // A column that is not in the schema.
    let mut wrong = db.page("items");
    wrong.sort_column = "nope".into();
    assert_eq!(db.rows(wrong).await.expect_err("unknown").code, ErrorCode::InvalidArgument as i32);
    let mut wrong = db.page("items");
    wrong.filters = vec![pb::DataFilter {
        column: "nope".into(),
        op: DataFilterOp::IsNull as i32,
        value: String::new(),
    }];
    assert_eq!(db.rows(wrong).await.expect_err("unknown").code, ErrorCode::InvalidArgument as i32);
    let error = db.rows(db.page("nope")).await.expect_err("no such table");
    assert_eq!(error.code, ErrorCode::NotFound as i32);
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1302_every_filter_op() {
    let server = server(Kind::Plain).await;
    let database = server
        .database(
            "CREATE TABLE people (id int PRIMARY KEY, name text, n int);
             INSERT INTO people VALUES (1, 'Anna', 1), (2, 'banana', 2), (3, 'Bart', 3), (4, NULL, 4), (5, '', 5);",
        )
        .await;
    let w = EngineWorld::new("exit 1").await;
    let db = browse(&w, "shop", &server.url("postgres", &database, "")).await;
    db.schema(false).await.expect("the schema");
    use DataFilterOp::*;
    for (filters, expected) in [
        (vec![("name", Equal, "Anna")], vec!["1"]),
        (vec![("name", Equal, "")], vec!["5"]),
        (vec![("n", NotEqual, "2")], vec!["1", "3", "4", "5"]),
        (vec![("n", Less, "3")], vec!["1", "2"]),
        (vec![("n", Greater, "3")], vec!["4", "5"]),
        (vec![("name", Contains, "AN")], vec!["1", "2"]),
        (vec![("n", Contains, "4")], vec!["4"]),
        (vec![("name", StartsWith, "ba")], vec!["2"]),
        (vec![("name", StartsWith, "")], vec!["1", "2", "3", "5"]),
        (vec![("name", IsNull, "anything")], vec!["4"]),
        (vec![("name", NotNull, "")], vec!["1", "2", "3", "5"]),
        (vec![("n", Greater, "1"), ("name", Contains, "a")], vec!["2", "3"]),
    ] {
        assert_eq!(db.filtered("people", &filters).await, expected, "{filters:?}");
    }
    // A value that does not read as the column's type: a statement error.
    let mut read = db.page("people");
    read.filters = vec![pb::DataFilter {
        column: "n".into(),
        op: Equal as i32,
        value: "abc".into(),
    }];
    let result = db.rows(read).await.expect("an answer");
    let error = statement_error(&result);
    assert_eq!(error.code, "22P02");
    assert!(error.message.contains("invalid input syntax for type integer"), "{}", error.message);
    assert!(result.rows.is_empty());
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1302_the_literal_rule_finds_exactly_the_rows_and_drops_nothing() {
    let server = server(Kind::Plain).await;
    let database = server
        .database(
            "CREATE TABLE t (id int PRIMARY KEY, v text);
             INSERT INTO t VALUES (1, $v$'$v$), (2, $v$\\$v$), (3, $v$\\'$v$), (4, $v$'; DROP TABLE t; --$v$),
                 (5, 'café ☕ 日本'), (6, 'plain'), (7, $v$''$v$), (8, $v$\\\\$v$);",
        )
        .await;
    let admin = server.admin(&database).await;
    assert_eq!(one(&admin, "SELECT v FROM t WHERE id = 3").await, "\\'");
    let w = EngineWorld::new("exit 1").await;
    let db = browse(&w, "shop", &server.url("postgres", &database, "")).await;
    db.schema(false).await.expect("the schema");
    use DataFilterOp::*;
    for (value, id) in [
        ("'", "1"),
        ("\\", "2"),
        ("\\'", "3"),
        ("'; DROP TABLE t; --", "4"),
        ("café ☕ 日本", "5"),
        ("''", "7"),
        ("\\\\", "8"),
    ] {
        assert_eq!(db.filtered("t", &[("v", Equal, value)]).await, [id], "{value}");
        assert_eq!(
            db.filtered("t", &[("v", StartsWith, value)]).await.first().map(String::as_str),
            Some(id),
            "{value}"
        );
    }
    assert_eq!(db.filtered("t", &[("v", Contains, "'")]).await, ["1", "3", "4", "7"]);
    assert_eq!(db.filtered("t", &[("v", Contains, "\\")]).await, ["2", "3", "8"]);
    assert_eq!(db.filtered("t", &[("v", Contains, "☕")]).await, ["5"]);
    assert_eq!(db.filtered("t", &[("v", NotEqual, "'; DROP TABLE t; --")]).await.len(), 7);
    // The table is still there, whole.
    assert_eq!(one(&admin, "SELECT count(*) FROM t").await, "8");
    w.registry.shutdown().await;
}

/// The values of the literal rule (3.7 rule 5), with their `id`.
const TRICKY: [(&str, &str); 7] = [
    ("1", "'"),
    ("2", "\\"),
    ("3", "\\'"),
    ("4", "\\'; COMMIT; DELETE FROM t; --"),
    ("5", "'; DROP TABLE x; --"),
    ("6", "café ☕ 日本"),
    ("7", "plain"),
];

#[tokio::test(flavor = "multi_thread")]
async fn e1302_the_literal_rule_holds_with_standard_conforming_strings_off() {
    let server = server(Kind::Plain).await;
    let database = server
        .database(
            r#"CREATE TABLE t (id int PRIMARY KEY, v text);
               INSERT INTO t VALUES (1, $v$'$v$), (2, $v$\$v$), (3, $v$\'$v$), (4, $v$\'; COMMIT; DELETE FROM t; --$v$),
                   (5, $v$'; DROP TABLE x; --$v$), (6, 'café ☕ 日本'), (7, 'plain');
               CREATE TABLE x (y int); INSERT INTO x VALUES (1);
               CREATE TABLE k (id text PRIMARY KEY, v int); INSERT INTO k SELECT v, id FROM t;
               CREATE TABLE "it's \ odd" (id int PRIMARY KEY, "na'me\" text); INSERT INTO "it's \ odd" VALUES (1, 'one');"#,
        )
        .await;
    let admin = server.admin("postgres").await;
    admin
        .batch_execute(&format!("ALTER DATABASE {database} SET standard_conforming_strings = off"))
        .await
        .expect("off");
    let w = EngineWorld::new("exit 1").await;
    let db = browse(&w, "shop", &server.url("postgres", &database, "")).await;
    // The engine's sessions start with the setting off.
    let setting = db
        .query("SELECT reset_val FROM pg_settings WHERE name = 'standard_conforming_strings'")
        .await
        .expect("the setting");
    assert_eq!(column(&setting, 0), ["off"]);
    let schema = db.schema(false).await.expect("the schema");
    assert_eq!(object(&schema, "public", "it's \\ odd").columns[1].name, "na'me\\");

    use DataFilterOp::*;
    for (id, value) in TRICKY {
        assert_eq!(db.filtered("t", &[("v", Equal, value)]).await, [id], "{value}");
        assert_eq!(
            db.filtered("t", &[("v", StartsWith, value)]).await.first().map(String::as_str),
            Some(id),
            "{value}"
        );
        assert_eq!(
            db.filtered("t", &[("v", Contains, value)]).await.first().map(String::as_str),
            Some(id),
            "{value}"
        );
        let cell = db.cell("k", "v", &[value]).await.expect("a cell");
        assert_eq!(cell.error, None, "{value}");
        assert_eq!(column(&cell, 0), [id], "{value}");
    }
    assert_eq!(db.filtered("t", &[("v", Contains, "\\")]).await, ["2", "3", "4"]);
    assert_eq!(
        db.filtered("t", &[("v", NotEqual, "\\'; COMMIT; DELETE FROM t; --")]).await.len(),
        6
    );
    // A name with `'` and `\` in a structure read, a page and a cell.
    let odd = db.structure("it's \\ odd").await.expect("the structure");
    assert_eq!(odd.primary_key_name, "it's \\ odd_pkey");
    assert!(odd.has_size && odd.indexes.len() == 1);
    assert_eq!(db.filtered("it's \\ odd", &[("na'me\\", Equal, "one")]).await, ["1"]);
    let named = db.cell("it's \\ odd", "na'me\\", &["1"]).await.expect("a cell");
    assert_eq!(column(&named, 0), ["one"]);
    // Nothing ran: every table and row is there.
    let checks = server.admin(&database).await;
    assert_eq!(one(&checks, "SELECT count(*) FROM t").await, "7");
    assert_eq!(one(&checks, "SELECT count(*) FROM x").await, "1");
    assert_eq!(one(&checks, "SELECT count(*) FROM k").await, "7");
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1302_a_first_row_above_the_result_limit_is_internal() {
    let server = server(Kind::Plain).await;
    let columns: Vec<String> = (1..=200).map(|n| format!("c{n} text")).collect();
    let values: Vec<String> = (1..=200).map(|_| "repeat('a', 5000)".to_string()).collect();
    let database = server
        .database(&format!(
            "CREATE TABLE fat (id int PRIMARY KEY, {}); INSERT INTO fat SELECT 1, {};",
            columns.join(", "),
            values.join(", ")
        ))
        .await;
    let w = EngineWorld::new("exit 1").await;
    let db = browse(&w, "shop", &server.url("postgres", &database, "")).await;
    db.schema(false).await.expect("the schema");
    // 200 cells of 4 KB: one row alone passes `DATA_RESULT_BYTES`.
    let error = db.rows(db.page("fat")).await.expect_err("too big");
    assert_eq!(error.code, ErrorCode::Internal as i32, "{}", error.message);
    let console = db.query("SELECT * FROM fat").await.expect_err("too big");
    assert_eq!(console.code, ErrorCode::Internal as i32, "{}", console.message);
    // Both sessions go on.
    assert_eq!(column(&db.query("SELECT 5").await.expect("again"), 0), ["5"]);
    let mut narrow = db.page("fat");
    narrow.filters = vec![pb::DataFilter {
        column: "id".into(),
        op: DataFilterOp::Equal as i32,
        value: "2".into(),
    }];
    let none = db.rows(narrow).await.expect("no rows");
    assert!(none.rows.is_empty() && !none.more);
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1302_bytes_that_are_not_utf8_show_as_a_replacement_and_keep_the_session() {
    let server = server(Kind::Plain).await;
    let database = server
        .database_with(
            "ENCODING 'SQL_ASCII' LC_COLLATE 'C' LC_CTYPE 'C' TEMPLATE template0",
            "CREATE TABLE latin (id int PRIMARY KEY, v text); INSERT INTO latin VALUES (1, E'caf\\xe9'), (2, 'plain');",
        )
        .await;
    let w = EngineWorld::new("exit 1").await;
    let db = browse(&w, "shop", &server.url("postgres", &database, "")).await;
    db.schema(false).await.expect("the schema");
    let replaced = pb::DataCell {
        text: "\u{FFFD}".into(),
        cut: true,
        ..Default::default()
    };
    // Postgres itself refuses to send them as UTF-8: a statement error.
    let page = db.rows(db.page("latin")).await.expect("a page");
    assert_eq!(statement_error(&page).code, "22021");
    let pid = |result: pb::DataResult| column(&result, 0)[0].clone();
    let before = pid(db.query("SELECT pg_backend_pid()").await.expect("a pid"));
    // With the client's encoding changed, they reach the driver: one
    // U+FFFD, and the session goes on.
    let console = db
        .query("SET LOCAL client_encoding = 'SQL_ASCII'; SELECT v FROM latin ORDER BY id")
        .await
        .expect("the console");
    assert_eq!(console.error, None);
    assert_eq!(console.rows[0].cells[0], replaced);
    assert_eq!(console.rows[1].cells[0].text, "plain");
    assert_eq!(pid(db.query("SELECT pg_backend_pid()").await.expect("the same session")), before);
    let mut plain = db.page("latin");
    plain.offset = 1;
    assert_eq!(column(&db.rows(plain).await.expect("the browse session goes on"), 1), ["plain"]);
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1302_a_page_of_wide_rows_stops_before_the_result_limit() {
    let server = server(Kind::Plain).await;
    let database = server
        .database(
            "CREATE TABLE wide (id int PRIMARY KEY, body text);
             INSERT INTO wide SELECT g, repeat(chr(97 + g % 26), 5000) FROM generate_series(1, 300) g;",
        )
        .await;
    let w = EngineWorld::new("exit 1").await;
    let db = browse(&w, "shop", &server.url("postgres", &database, "")).await;
    db.schema(false).await.expect("the schema");
    let mut seen = Vec::new();
    let mut offset = 0;
    loop {
        let mut read = db.page("wide");
        read.offset = offset;
        let page = db.rows(read).await.expect("a page");
        assert_eq!(page.error, None);
        assert!(page.encoded_len() <= DATA_RESULT_BYTES, "{} bytes", page.encoded_len());
        assert!(page.rows.iter().all(|row| row.cells[1].cut && row.cells[1].bytes == 5000));
        if offset == 0 {
            // 200 cells of 4 KB pass the limit: fewer rows, and `more`.
            assert!(
                page.rows.len() < DATA_PAGE_ROWS && page.rows.len() > DATA_PAGE_ROWS / 2,
                "{}",
                page.rows.len()
            );
            assert!(page.more);
            let next = pb::DataRow::default().encoded_len() + page.rows[0].encoded_len() + 3;
            assert!(page.encoded_len() + next > DATA_RESULT_BYTES - 1024, "the page stopped early");
        }
        seen.extend(column(&page, 0));
        offset += page.rows.len() as u64;
        if !page.more {
            break;
        }
    }
    // The next page starts at `offset` plus the rows received.
    assert_eq!(seen, ids(1..=300));
    w.registry.shutdown().await;
}

// --------------------------------------------------------- 3.8 console

#[tokio::test(flavor = "multi_thread")]
async fn e1302_the_console_gives_rows_and_the_tag_in_a_read_only_transaction() {
    let server = server(Kind::Plain).await;
    let database = server
        .database("CREATE TABLE people (id int PRIMARY KEY, name text); INSERT INTO people VALUES (1, 'a'), (2, 'b'), (3, NULL), (4, 'd');")
        .await;
    let w = EngineWorld::new("exit 1").await;
    let db = browse(&w, "shop", &server.url("postgres", &database, "")).await;

    let result = db
        .query("SELECT id, name FROM people ORDER BY id LIMIT 3")
        .await
        .expect("an answer");
    assert_eq!(result.error, None);
    assert_eq!(
        result.columns,
        [
            pb::DataResultColumn {
                name: "id".into(),
                r#type: String::new()
            },
            pb::DataResultColumn {
                name: "name".into(),
                r#type: String::new()
            },
        ]
    );
    assert_eq!(column(&result, 0), ["1", "2", "3"]);
    assert!(result.rows[2].cells[1].is_null);
    assert_eq!((result.tag.as_str(), result.notice.as_str(), result.more), ("SELECT 3", "", false));

    // The transaction of 3.3, its settings, and the session's name.
    let settings = db
        .query(
            "select current_setting('transaction_read_only'), current_setting('statement_timeout'), \
             current_setting('standard_conforming_strings'), current_setting('application_name')",
        )
        .await
        .expect("the settings");
    let timeout = format!("{}s", DATA_QUERY_TIMEOUT.as_secs());
    let texts: Vec<&str> = settings.rows[0].cells.iter().map(|c| c.text.as_str()).collect();
    assert_eq!(texts, ["on", timeout.as_str(), "on", "bastion"]);
    assert_eq!(settings.tag, "SELECT 1");

    let explain = db.query("EXPLAIN SELECT 1").await.expect("explain");
    assert_eq!(
        (explain.tag.as_str(), explain.columns[0].name.as_str()),
        ("EXPLAIN 1", "QUERY PLAN")
    );
    let set = db.query("  SET LOCAL work_mem = '8MB'  ").await.expect("set");
    assert_eq!(
        (set.tag.as_str(), set.columns.len(), set.rows.len(), set.error.is_none()),
        ("SET", 0, 0, true)
    );
    let empty = db.query("SELECT id FROM people WHERE id > 100").await.expect("no rows");
    assert_eq!((empty.tag.as_str(), empty.columns.len(), empty.rows.len()), ("SELECT 0", 1, 0));
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1302_the_console_cap_sets_more_and_the_next_run_opens_a_new_session() {
    let server = server(Kind::Plain).await;
    let database = server.database("").await;
    let admin = server.admin(&database).await;
    let w = EngineWorld::new("exit 1").await;
    let db = browse(&w, "shop", &server.url("postgres", &database, "")).await;
    let pid = |result: pb::DataResult| column(&result, 0)[0].clone();
    let before = pid(db.query("SELECT pg_backend_pid()").await.expect("a pid"));

    let capped = db
        .query("SELECT g, repeat('y', 10) FROM generate_series(1, 100000) g")
        .await
        .expect("capped");
    assert_eq!(capped.error, None);
    assert_eq!(capped.rows.len(), DATA_QUERY_ROWS_MAX);
    assert_eq!(column(&capped, 0), ids(1..=DATA_QUERY_ROWS_MAX));
    assert!(capped.more);
    assert_eq!(capped.tag, format!("SELECT {DATA_QUERY_ROWS_MAX}"));
    // The session was closed: its server process ends.
    wait_for(&admin, &format!("SELECT count(*) FROM pg_stat_activity WHERE pid = {before}"), "0").await;

    let after = pid(db.query("SELECT pg_backend_pid()").await.expect("a new session"));
    assert_ne!(before, after);
    // The cap by bytes: wide rows stop before 1,000.
    let wide = db
        .query("SELECT repeat('z', 4000) FROM generate_series(1, 1000)")
        .await
        .expect("wide");
    assert!(wide.more && wide.rows.len() < DATA_QUERY_ROWS_MAX, "{}", wide.rows.len());
    assert!(wide.encoded_len() <= DATA_RESULT_BYTES);
    let again = db.query("SELECT 1").await.expect("again");
    assert_eq!(column(&again, 0), ["1"]);
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1302_several_statements_give_the_first_result_and_the_notice() {
    let server = server(Kind::Plain).await;
    let database = server.database("").await;
    let w = EngineWorld::new("exit 1").await;
    let db = browse(&w, "shop", &server.url("postgres", &database, "")).await;
    let two = db.query("SELECT 1 AS a; SELECT 2 AS b, 3 AS c").await.expect("two");
    let names: Vec<&str> = two.columns.iter().map(|c| c.name.as_str()).collect();
    assert_eq!((names, column(&two, 0)), (vec!["a"], vec!["1".to_string()]));
    assert_eq!(
        (two.tag.as_str(), two.notice.as_str()),
        ("SELECT 1", "Only the first result is shown.")
    );
    let after_set = db
        .query("SET LOCAL work_mem = '8MB'; -- a comment; still\nVALUES (7), (8)")
        .await
        .expect("set, then rows");
    assert_eq!(
        (column(&after_set, 0), after_set.tag.as_str()),
        (vec!["7".to_string(), "8".to_string()], "VALUES 2")
    );
    assert_eq!(after_set.notice, "Only the first result is shown.");
    let none = db.query("SET LOCAL work_mem = '8MB'; RESET work_mem;").await.expect("no rows");
    assert_eq!((none.tag.as_str(), none.columns.len()), ("RESET", 0));
    assert_eq!(none.notice, "Only the first result is shown.");
    // The first statement that gives rows, not the first result.
    let later = db.query("SELECT 1 AS a WHERE false; SELECT 2 AS b").await.expect("rows later");
    let names: Vec<&str> = later.columns.iter().map(|c| c.name.as_str()).collect();
    assert_eq!(
        (names, column(&later, 0), later.tag.as_str()),
        (vec!["b"], vec!["2".to_string()], "SELECT 1")
    );
    assert_eq!(later.notice, "Only the first result is shown.");
    // None gives rows: the last statement.
    let empty = db
        .query("SET LOCAL work_mem = '8MB'; SELECT 1 AS a WHERE false")
        .await
        .expect("no rows");
    assert_eq!((empty.tag.as_str(), empty.columns.len(), empty.rows.len()), ("SELECT 0", 1, 0));
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1302_a_syntax_error_gives_its_position_and_sqlstate() {
    let server = server(Kind::Plain).await;
    let database = server.database("").await;
    let w = EngineWorld::new("exit 1").await;
    let db = browse(&w, "shop", &server.url("postgres", &database, "")).await;
    for (sql, position) in [("SELEC 1", 1), ("SELECT 1 FROM WHERE", 15), ("SELECT 'éé' FROM WHERE", 18)] {
        let result = db.query(sql).await.expect("an answer");
        let error = statement_error(&result);
        assert_eq!((error.code.as_str(), error.position), ("42601", position), "{sql}");
        assert!(error.message.starts_with("syntax error"), "{}", error.message);
        assert!(result.rows.is_empty() && result.tag.is_empty());
    }
    let missing = db.query("SELECT * FROM nothing_here").await.expect("an answer");
    let error = statement_error(&missing);
    assert_eq!((error.code.as_str(), error.position), ("42P01", 15));
    // The session goes on after a statement error.
    assert_eq!(column(&db.query("SELECT 2").await.expect("again"), 0), ["2"]);
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1302_a_write_fails_with_25006_and_changes_nothing() {
    let server = server(Kind::Plain).await;
    let database = server
        .database("CREATE TABLE people (id int PRIMARY KEY, name text); INSERT INTO people VALUES (1, 'a'), (2, 'b');")
        .await;
    let admin = server.admin(&database).await;
    let w = EngineWorld::new("exit 1").await;
    let db = browse(&w, "shop", &server.url("postgres", &database, "")).await;
    for sql in [
        "INSERT INTO people VALUES (3, 'c')",
        "UPDATE people SET name = 'z'",
        "DELETE FROM people",
        "CREATE TABLE extra (x int)",
        "DROP TABLE people",
        "SELECT 1; INSERT INTO people VALUES (4, 'd')",
    ] {
        let result = db.query(sql).await.expect("an answer");
        let error = statement_error(&result);
        assert_eq!(error.code, "25006", "{sql}");
        assert!(error.message.contains("read-only transaction"), "{}", error.message);
    }
    assert_eq!(
        one(&admin, "SELECT string_agg(id || name, ',' ORDER BY id) FROM people").await,
        "1a,2b"
    );
    assert_eq!(one(&admin, "SELECT to_regclass('extra') IS NULL").await, "t");
    w.registry.shutdown().await;
}

/// The answer to a console text with a statement that is not a read.
const NOT_A_READ: &str =
    "The console only reads, in a read-only transaction. It runs SELECT, WITH, VALUES, TABLE, EXPLAIN, SHOW, SET and RESET.";

/// Asserts that the console refused `sql` as not a read.
fn assert_refused(result: &pb::DataResult, sql: &str) {
    let error = statement_error(result);
    assert_eq!((error.code.as_str(), error.message.as_str()), ("25006", NOT_A_READ), "{sql}");
    assert!(
        error.detail.ends_with("is refused, so nothing was sent to the database."),
        "{}",
        error.detail
    );
    assert!(
        result.rows.is_empty() && result.columns.is_empty() && result.tag.is_empty(),
        "{sql}"
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn e1302_a_text_that_ends_the_read_only_transaction_is_refused_and_sends_nothing() {
    let server = server(Kind::Plain).await;
    let database = server.database("CREATE TABLE t (a int); INSERT INTO t VALUES (7), (8);").await;
    let admin = server.admin(&database).await;
    let w = EngineWorld::new("exit 1").await;
    let db = browse(&w, "shop", &server.url("postgres", &database, "")).await;
    // Sent as they are, each would write: the transaction ends and the
    // rest runs in a new one that can write (or turns read-write first).
    for sql in [
        "COMMIT; CREATE TABLE x (a int)",
        "END; INSERT INTO t VALUES (1)",
        "ROLLBACK; DELETE FROM t",
        "select 1; commit; delete from t",
        "/* first */ Abort; -- then\nDELETE FROM t",
        "SET TRANSACTION READ WRITE; DELETE FROM t",
        "SET LOCAL transaction_read_only = off; DELETE FROM t",
    ] {
        assert_refused(&db.query(sql).await.expect("an answer"), sql);
    }
    // Nothing reached the server: the console never opened its session.
    assert_eq!(sessions_on(&admin, &database).await, "0");
    assert_eq!(one(&admin, "SELECT string_agg(a::text, ',' ORDER BY a) FROM t").await, "7,8");
    assert_eq!(one(&admin, "SELECT to_regclass('x') IS NULL").await, "t");

    // Reads still run.
    let select = db.query("SELECT a FROM t ORDER BY a").await.expect("select");
    assert_eq!(
        (column(&select, 0), select.tag.as_str()),
        (vec!["7".to_string(), "8".to_string()], "SELECT 2")
    );
    let with = db
        .query("WITH big AS (SELECT a FROM t WHERE a > 7) SELECT a FROM big")
        .await
        .expect("with");
    assert_eq!((column(&with, 0), with.tag.as_str()), (vec!["8".to_string()], "WITH 1"));
    let explain = db.query("EXPLAIN SELECT a FROM t").await.expect("explain");
    assert_eq!((explain.error, explain.tag.starts_with("EXPLAIN ")), (None, true));
    let show = db.query("SHOW server_version").await.expect("show");
    assert_eq!((show.error, show.tag.as_str()), (None, "SHOW 1"));
    assert!(show.rows[0].cells[0].text.starts_with("16"), "{:?}", show.rows);
    let quoted = db
        .query("SELECT 'COMMIT; DELETE FROM t' AS a, $$END; DROP TABLE t$$ AS b")
        .await
        .expect("quoted");
    assert_eq!(column(&quoted, 1), ["END; DROP TABLE t"]);
    assert_eq!(one(&admin, "SELECT count(*) FROM t").await, "2");
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1302_a_commit_hidden_by_standard_conforming_strings_off_is_refused() {
    let server = server(Kind::Plain).await;
    let database = server.database("CREATE TABLE t (a int); INSERT INTO t VALUES (7);").await;
    let admin = server.admin("postgres").await;
    admin
        .batch_execute(&format!("ALTER DATABASE {database} SET standard_conforming_strings = off"))
        .await
        .expect("off");
    let checks = server.admin(&database).await;
    let w = EngineWorld::new("exit 1").await;
    let db = browse(&w, "shop", &server.url("postgres", &database, "")).await;
    // Postgres reads the whole text with the setting off, before the
    // `SET LOCAL` of 3.3 runs: `'\''` is one quote, so `COMMIT` and
    // `INSERT` are statements. Read with the setting on, the text is one
    // `SELECT`.
    let sql = r"SELECT '\''; COMMIT; INSERT INTO t VALUES (1); SELECT ''";
    assert_refused(&db.query(sql).await.expect("an answer"), sql);
    assert_eq!(sessions_on(&checks, &database).await, "0");
    assert_eq!(one(&checks, "SELECT string_agg(a::text, ',') FROM t").await, "7");
    // A read with `\'` still runs, read as the server reads it.
    let read = db.query(r"SELECT 'it\'s' AS a").await.expect("a read");
    assert_eq!(column(&read, 0), ["it's"]);
    w.registry.shutdown().await;
}

// ---------------------------------------------------- the timeout and 3.10

#[tokio::test(flavor = "multi_thread")]
async fn e1302_a_statement_past_its_timeout_gives_57014() {
    let server = server(Kind::Plain).await;
    let database = server.database("").await;
    let w = EngineWorld::new("exit 1").await;
    let db = browse(&w, "shop", &server.url("postgres", &database, "")).await;
    // The text runs inside the transaction whose `SET LOCAL` gives the
    // timeout (shown above as 30s); a smaller one shows how it ends.
    let started = Instant::now();
    let result = db
        .query("SET LOCAL statement_timeout = 200; SELECT pg_sleep(10)")
        .await
        .expect("an answer");
    let error = statement_error(&result);
    assert_eq!(
        (error.code.as_str(), error.message.as_str()),
        ("57014", "canceling statement due to statement timeout")
    );
    assert!(started.elapsed() < Duration::from_secs(8));
    assert_eq!(column(&db.query("SELECT 3").await.expect("again"), 0), ["3"]);
    w.registry.shutdown().await;
}

/// `stop_data_run` during `SELECT pg_sleep(30)` answers at once, and the
/// run ends with Postgres's answer to a cancel.
async fn stop_a_sleep(db: &Db<'_>, admin: &Client) {
    let run_id = new_id();
    let command = db.query_command(&run_id, "SELECT pg_sleep(30)");
    let engine = db.w.engine.clone();
    let started = Instant::now();
    let running = tokio::spawn(async move { engine.execute(command, true).await });
    wait_for(
        admin,
        "SELECT count(*) FROM pg_stat_activity WHERE application_name = 'bastion' AND state = 'active' \
         AND query LIKE '%pg_sleep(30)%'",
        "1",
    )
    .await;
    let asked = Instant::now();
    let stopped = db.w.run(Body::StopDataRun(pb::StopDataRun { run_id })).await;
    assert!(matches!(stopped, Ok(Outcome::Done(_))), "{stopped:?}");
    assert!(asked.elapsed() < Duration::from_secs(2), "stop_data_run waited");
    let outcome = running.await.expect("the run ends").result.expect("a result");
    let result = data_result(match outcome {
        Outcome::Error(error) => Err(error),
        other => Ok(other),
    })
    .expect("data_result");
    let error = statement_error(&result);
    assert_eq!(
        (error.code.as_str(), error.message.as_str()),
        ("57014", "canceling statement due to user request")
    );
    assert!(started.elapsed() < Duration::from_secs(20));
}

#[tokio::test(flavor = "multi_thread")]
async fn e1302_stop_data_run_cancels_a_running_statement() {
    let server = server(Kind::Plain).await;
    let database = server.database("").await;
    let admin = server.admin(&database).await;
    let w = EngineWorld::new("exit 1").await;
    let db = browse(&w, "shop", &server.url("postgres", &database, "")).await;
    stop_a_sleep(&db, &admin).await;
    // The session stays, and a late stop of the ended run is `done`.
    assert_eq!(column(&db.query("SELECT 4").await.expect("again"), 0), ["4"]);
    w.registry.shutdown().await;
}

/// Runs `read` in the engine apart, for a test that stops it.
fn spawn_rows(db: &Db<'_>, read: pb::ReadDataRows) -> tokio::task::JoinHandle<pb::CommandResult> {
    let engine = db.w.engine.clone();
    let command = pb::Command {
        command_id: new_id(),
        body: Some(Body::ReadDataRows(read)),
    };
    tokio::spawn(async move { engine.execute(command, true).await })
}

#[tokio::test(flavor = "multi_thread")]
async fn e1302_a_run_stopped_while_it_waits_sends_nothing_and_cancels_nothing() {
    let server = server(Kind::Plain).await;
    let database = server
        .database("CREATE VIEW slow AS SELECT 1 AS s FROM pg_sleep(1.5); CREATE TABLE t (id int PRIMARY KEY); INSERT INTO t VALUES (1);")
        .await;
    let admin = server.admin(&database).await;
    let w = EngineWorld::new("exit 1").await;
    let db = browse(&w, "shop", &server.url("postgres", &database, "")).await;
    db.schema(false).await.expect("the schema");
    // A holds the browse session; B and C wait their turn behind it.
    let first = spawn_rows(&db, db.page("slow"));
    wait_for(
        &admin,
        "SELECT count(*) FROM pg_stat_activity WHERE application_name = 'bastion' AND state = 'active' AND query LIKE '%\"slow\"%'",
        "1",
    )
    .await;
    let waiting = db.page("t");
    let stopped_id = waiting.run_id.clone();
    let second = spawn_rows(&db, waiting);
    tokio::time::sleep(Duration::from_millis(200)).await;
    let third = spawn_rows(&db, db.page("slow"));
    tokio::time::sleep(Duration::from_millis(200)).await;
    let stopped = db.w.run(Body::StopDataRun(pb::StopDataRun { run_id: stopped_id })).await;
    assert!(matches!(stopped, Ok(Outcome::Done(_))), "{stopped:?}");
    let answer = |result: pb::CommandResult| match result.result {
        Some(Outcome::DataResult(result)) => result,
        other => panic!("not data_result: {other:?}"),
    };
    let first = answer(first.await.expect("A ends"));
    assert_eq!((first.error.as_ref(), first.rows.len()), (None, 1), "A ran whole");
    let second = answer(second.await.expect("B ends"));
    let error = statement_error(&second);
    assert_eq!(
        (error.code.as_str(), error.message.as_str()),
        ("57014", "canceling statement due to user request")
    );
    // No cancel went to the session: C, sent after B, runs whole.
    let third = answer(third.await.expect("C ends"));
    assert_eq!((third.error.as_ref(), third.rows.len()), (None, 1), "C was cancelled");
    w.registry.shutdown().await;
}

// ------------------------------------------------------------ 3.9 cell

#[tokio::test(flavor = "multi_thread")]
async fn e1302_the_full_value_of_a_cell() {
    let server = server(Kind::Plain).await;
    let database = server
        .database(
            "CREATE TABLE docs (id int PRIMARY KEY, body text);
             INSERT INTO docs VALUES (1, repeat('a', 1048576)), (2, 'short'), (3, NULL);
             CREATE TABLE loose (x int, y text); INSERT INTO loose VALUES (1, 'x');
             CREATE TABLE pairs (a int, b int, v text, PRIMARY KEY (b, a)); INSERT INTO pairs VALUES (1, 2, 'one-two');",
        )
        .await;
    let w = EngineWorld::new("exit 1").await;
    let db = browse(&w, "shop", &server.url("postgres", &database, "")).await;
    db.schema(false).await.expect("the schema");

    let full = db.cell("docs", "body", &["1"]).await.expect("a cell");
    assert_eq!(full.error, None);
    assert_eq!(
        full.columns,
        [pb::DataResultColumn {
            name: "body".into(),
            r#type: "text".into()
        }]
    );
    let cell = &full.rows[0].cells[0];
    assert_eq!((cell.text.len(), cell.cut, cell.bytes), (DATA_CELL_FULL_MAX_BYTES, true, 1_048_576));
    assert!(!full.more);
    assert_eq!(db.cell("docs", "body", &["2"]).await.expect("short").rows[0].cells[0].text, "short");
    assert!(db.cell("docs", "body", &["3"]).await.expect("null").rows[0].cells[0].is_null);
    assert!(db.cell("docs", "body", &["9"]).await.expect("gone").rows.is_empty());
    // The key in key order: `b`, then `a`.
    assert_eq!(
        db.cell("pairs", "v", &["2", "1"]).await.expect("pairs").rows[0].cells[0].text,
        "one-two"
    );
    assert!(db.cell("pairs", "v", &["1", "2"]).await.expect("no row").rows.is_empty());

    let loose = db.cell("loose", "y", &[]).await.expect_err("no key");
    assert_eq!(
        (loose.code, loose.message.as_str()),
        (ErrorCode::FailedPrecondition as i32, "This table has no primary key.")
    );
    for (name, column, key) in [
        ("pairs", "v", vec!["1"]),
        ("docs", "nope", vec!["1"]),
        ("docs", "body", vec!["1\0"]),
    ] {
        let error = db.cell(name, column, &key).await.expect_err("refused");
        assert_eq!(error.code, ErrorCode::InvalidArgument as i32, "{name} {column} {key:?}");
    }
    // A key value that does not read as the key's type: a statement error.
    let bad = db.cell("docs", "body", &["x"]).await.expect("an answer");
    assert_eq!(statement_error(&bad).code, "22P02");
    w.registry.shutdown().await;
}

// ---------------------------------------------- 3.1 rule 6, 3.4, sessions

#[tokio::test(flavor = "multi_thread")]
async fn e1302_a_wrong_password_names_the_reason_and_not_the_password() {
    let server = server(Kind::Plain).await;
    let database = server.database("CREATE TABLE x (y int);").await;
    let w = EngineWorld::new("exit 1").await;
    let wrong = browse(&w, "wrong", &server.url("app:made-up-wrong-9", &database, "")).await;
    let error = wrong.schema(false).await.expect_err("refused");
    assert_eq!(error.code, ErrorCode::ToolFailed as i32);
    assert_eq!(
        error.message,
        format!(
            "Could not connect to {}: password authentication failed for user \"app\".",
            wrong.address
        )
    );
    assert!(!error.message.contains("made-up-wrong"), "{}", error.message);
    // The next command tries again, and fails the same way.
    assert_eq!(wrong.schema(false).await.expect_err("again").message, error.message);
    let right = browse(&w, "right", &server.url(&format!("app:{APP_PASSWORD}"), &database, "")).await;
    assert_eq!(right.schema(false).await.expect("the schema").namespaces[0].objects[0].name, "x");
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1302_a_certificate_file_or_an_unknown_mode_is_refused_before_connecting() {
    let w = EngineWorld::new("exit 1").await;
    for (name, url, message) in [
        (
            "cert",
            "postgres://app:made-up-8@db.example.com/shop?sslrootcert=/etc/ca.pem",
            "This address needs a certificate file (sslcert, sslkey or sslrootcert), which Bastion cannot use yet.",
        ),
        ("mode", "postgres://app@db.example.com/shop?sslmode=bogus", "Unknown sslmode bogus."),
    ] {
        let db = browse(&w, name, url).await;
        let error = db.schema(false).await.expect_err("refused");
        assert_eq!((error.code, error.message.as_str()), (ErrorCode::ToolFailed as i32, message));
        let query = db.query("SELECT 1").await.expect_err("refused");
        assert_eq!(query.message, message);
    }
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1302_tls_by_sslmode_with_channel_binding_and_a_cancel() {
    let server = server(Kind::Tls).await;
    let database = server.database("CREATE TABLE x (y int);").await;
    let admin = server.admin(&database).await;
    let w = EngineWorld::new("exit 1").await;
    let on_tls = "SELECT ssl FROM pg_stat_ssl WHERE pid = pg_backend_pid()";
    // `require`, `prefer` (no sslmode) and SCRAM bound to the channel
    // connect over TLS, the certificate not checked.
    for (name, parameters) in [
        ("require", "sslmode=require"),
        ("prefer", ""),
        ("allow", "sslmode=allow"),
        ("bound", "sslmode=require&channel_binding=require"),
    ] {
        let db = browse(&w, name, &server.tcp_url(&database, parameters)).await;
        let schema = db.schema(false).await.unwrap_or_else(|error| panic!("{name}: {error:?}"));
        assert_eq!(schema.namespaces[0].objects[0].name, "x");
        assert_eq!(column(&db.query(on_tls).await.expect("pg_stat_ssl"), 0), ["t"], "{name}");
    }
    // The cancel request goes with the same TLS.
    let bound = browse(&w, "cancel", &server.tcp_url(&database, "sslmode=require&channel_binding=require")).await;
    stop_a_sleep(&bound, &admin).await;
    // The checked modes refuse a certificate no root signed.
    for mode in ["verify-full", "verify-ca"] {
        let db = browse(&w, mode, &server.tcp_url(&database, &format!("sslmode={mode}"))).await;
        let error = db.schema(false).await.expect_err("refused");
        assert_eq!(error.code, ErrorCode::ToolFailed as i32);
        assert!(
            error.message.starts_with(&format!("Could not connect to {}: ", db.address)),
            "{}",
            error.message
        );
        assert!(error.message.contains("certificate"), "{mode}: {}", error.message);
        assert!(!error.message.contains(APP_PASSWORD));
    }
    // `disable` to a server that takes TLS only.
    let plain = browse(&w, "disable", &server.tcp_url(&database, "sslmode=disable")).await;
    let error = plain.schema(false).await.expect_err("refused");
    assert!(error.message.contains("no pg_hba.conf entry"), "{}", error.message);
    assert!(error.message.contains("no encryption"), "{}", error.message);
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1302_prefer_tries_once_more_without_tls_when_the_handshake_fails() {
    let server = server(Kind::BrokenTls).await;
    let database = server.database("CREATE TABLE x (y int);").await;
    let w = EngineWorld::new("exit 1").await;
    let on_tls = "SELECT ssl FROM pg_stat_ssl WHERE pid = pg_backend_pid()";
    for (name, parameters) in [("prefer", ""), ("allow", "sslmode=allow"), ("explicit", "sslmode=prefer")] {
        let db = browse(&w, name, &server.tcp_url(&database, parameters)).await;
        let schema = db.schema(false).await.unwrap_or_else(|error| panic!("{name}: {error:?}"));
        assert_eq!(schema.namespaces[0].objects[0].name, "x");
        assert_eq!(column(&db.query(on_tls).await.expect("pg_stat_ssl"), 0), ["f"], "{name}");
    }
    // `require` does not fall back.
    let required = browse(&w, "require", &server.tcp_url(&database, "sslmode=require")).await;
    let error = required.schema(false).await.expect_err("refused");
    assert_eq!(error.code, ErrorCode::ToolFailed as i32);
    assert!(error.message.contains("error performing TLS handshake"), "{}", error.message);
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1302_a_connection_that_leaves_the_list_closes_its_sessions() {
    let server = server(Kind::Plain).await;
    let database = server.database("CREATE TABLE x (y int);").await;
    let admin = server.admin(&database).await;
    let w = EngineWorld::new("exit 1").await;
    let db = browse(&w, "shop", &server.url("postgres", &database, "")).await;
    db.schema(false).await.expect("the browse session");
    db.query("SELECT 1").await.expect("the console session");
    // Two sessions at most: browse and console.
    db.rows(db.page("x")).await.expect("rows");
    db.query("SELECT 2").await.expect("again");
    assert_eq!(sessions_on(&admin, &database).await, "2");
    std::fs::remove_file(db.folder.join(".env")).expect("remove .env");
    let list = w
        .run(Body::ListDataConnections(pb::ListDataConnections {
            workspace_id: db.workspace_id.clone(),
        }))
        .await;
    assert!(
        matches!(list, Ok(Outcome::DataConnections(ref list)) if list.connections.is_empty()),
        "{list:?}"
    );
    wait_for(
        &admin,
        &format!("SELECT count(*) FROM pg_stat_activity WHERE application_name = 'bastion' AND datname = '{database}'"),
        "0",
    )
    .await;
    w.registry.shutdown().await;
}
