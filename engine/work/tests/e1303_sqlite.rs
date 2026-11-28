//! Acceptance tests of card E1303: the SQLite driver of the database browser
//! (CONTRACTS-13.md 3.3, 3.5 to 3.11), through a whole engine.
//!
//! Every database is a file that the test makes in the folder of a temp
//! workspace; no test opens a file outside it.

mod common;

use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use common::engine_world::EngineWorld;
use bastion_core::limits::{DATA_CELL_MAX_BYTES, DATA_PAGE_ROWS, DATA_QUERY_ROWS_MAX, DATA_RESULT_BYTES};
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::{DataFilterOp, DataObjectKind, ErrorCode};
use prost::Message;
use rusqlite::Connection;

const READ_ONLY: &str = "attempt to write a readonly database";

/// A query that never ends by itself.
const ENDLESS: &str = "WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c) SELECT count(*) FROM c";

/// An engine with one workspace of a plain folder, `home/Code/app`.
struct World {
    w: EngineWorld,
    workspace_id: String,
    ws: PathBuf,
}

impl World {
    async fn new() -> World {
        let w = EngineWorld::new("exit 1").await;
        let ws = w.top.join("home/Code/app");
        std::fs::create_dir_all(&ws).expect("the folder");
        let project = w.open(&ws).await;
        let workspace_id = w.only_workspace(&project.project_id).workspace_id;
        World { w, workspace_id, ws }
    }

    /// Makes the SQLite file `path` of the workspace with `sql`.
    fn make(&self, path: &str, sql: &str) {
        let file = self.ws.join(path);
        if let Some(parent) = file.parent() {
            std::fs::create_dir_all(parent).expect("folders");
        }
        Connection::open(&file).expect("open").execute_batch(sql).expect("the test's SQL");
    }

    /// The `connection_id` of the SQLite file `path`, from the finder.
    async fn connection(&self, path: &str) -> String {
        let list = match self
            .w
            .run(Body::ListDataConnections(pb::ListDataConnections {
                workspace_id: self.workspace_id.clone(),
            }))
            .await
        {
            Ok(Outcome::DataConnections(list)) => list,
            other => panic!("not data_connections: {other:?}"),
        };
        list.connections
            .iter()
            .find(|connection| connection.address == path)
            .unwrap_or_else(|| panic!("no connection {path} in {list:?}"))
            .connection_id
            .clone()
    }

    async fn schema(&self, connection_id: &str, refresh: bool) -> Result<pb::DataSchema, pb::Error> {
        let body = Body::ReadDataSchema(pb::ReadDataSchema {
            workspace_id: self.workspace_id.clone(),
            connection_id: connection_id.into(),
            refresh,
        });
        match self.w.run(body).await {
            Ok(Outcome::DataSchema(schema)) => Ok(schema),
            Err(error) => Err(error),
            other => panic!("not data_schema: {other:?}"),
        }
    }

    async fn structure(&self, connection_id: &str, namespace: &str, name: &str) -> Result<pb::DataStructure, pb::Error> {
        let body = Body::ReadDataStructure(pb::ReadDataStructure {
            workspace_id: self.workspace_id.clone(),
            connection_id: connection_id.into(),
            namespace: namespace.into(),
            name: name.into(),
        });
        match self.w.run(body).await {
            Ok(Outcome::DataStructure(structure)) => Ok(structure),
            Err(error) => Err(error),
            other => panic!("not data_structure: {other:?}"),
        }
    }

    async fn result(&self, body: Body) -> Result<pb::DataResult, pb::Error> {
        match self.w.run(body).await {
            Ok(Outcome::DataResult(result)) => Ok(result),
            Err(error) => Err(error),
            other => panic!("not data_result: {other:?}"),
        }
    }

    fn rows_body(&self, connection_id: &str, name: &str) -> pb::ReadDataRows {
        pb::ReadDataRows {
            workspace_id: self.workspace_id.clone(),
            connection_id: connection_id.into(),
            run_id: new_id(),
            namespace: "main".into(),
            name: name.into(),
            ..Default::default()
        }
    }

    async fn rows(&self, read: pb::ReadDataRows) -> Result<pb::DataResult, pb::Error> {
        self.result(Body::ReadDataRows(read)).await
    }

    fn query_body(&self, connection_id: &str, run_id: &str, sql: &str) -> Body {
        Body::RunDataQuery(pb::RunDataQuery {
            workspace_id: self.workspace_id.clone(),
            connection_id: connection_id.into(),
            run_id: run_id.into(),
            sql: sql.into(),
        })
    }

    async fn query(&self, connection_id: &str, sql: &str) -> Result<pb::DataResult, pb::Error> {
        self.result(self.query_body(connection_id, &new_id(), sql)).await
    }

    async fn cell(&self, connection_id: &str, name: &str, column: &str, key: &[&str]) -> Result<pb::DataResult, pb::Error> {
        self.result(Body::ReadDataCell(pb::ReadDataCell {
            workspace_id: self.workspace_id.clone(),
            connection_id: connection_id.into(),
            run_id: new_id(),
            namespace: "main".into(),
            name: name.into(),
            column: column.into(),
            key: key.iter().map(|text| text.to_string()).collect(),
        }))
        .await
    }

    async fn end(self) {
        self.w.registry.shutdown().await;
    }
}

fn filter(column: &str, op: DataFilterOp, value: &str) -> pb::DataFilter {
    pb::DataFilter {
        column: column.into(),
        op: op as i32,
        value: value.into(),
    }
}

/// The texts of column `index` of every row.
fn column_of(result: &pb::DataResult, index: usize) -> Vec<String> {
    assert!(result.error.is_none(), "{:?}", result.error);
    result.rows.iter().map(|row| row.cells[index].text.clone()).collect()
}

fn statement_error(result: &pb::DataResult) -> &pb::DataQueryError {
    result.error.as_ref().unwrap_or_else(|| panic!("no statement error: {result:?}"))
}

fn object<'a>(schema: &'a pb::DataSchema, name: &str) -> &'a pb::DataObject {
    schema.namespaces[0]
        .objects
        .iter()
        .find(|object| object.name == name)
        .unwrap_or_else(|| panic!("no object {name}"))
}

/// The names of the files of a folder.
fn files_of(folder: &Path) -> Vec<String> {
    let mut names: Vec<String> = std::fs::read_dir(folder)
        .expect("the folder")
        .map(|entry| entry.expect("an entry").file_name().to_string_lossy().into_owned())
        .collect();
    names.sort();
    names
}

const SHOP: &str = "
    CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT NOT NULL, note, age INT DEFAULT 0);
    CREATE TABLE orders (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER REFERENCES users (id) ON DELETE CASCADE ON UPDATE SET NULL,
        total REAL,
        code TEXT UNIQUE
    );
    CREATE INDEX orders_by_total ON orders (total DESC);
    CREATE TRIGGER orders_touch AFTER INSERT ON orders BEGIN SELECT 1; END;
    CREATE TABLE pairs (b TEXT, a INTEGER, twice INTEGER GENERATED ALWAYS AS (a * 2) VIRTUAL, PRIMARY KEY (a, b)) WITHOUT ROWID;
    CREATE TABLE tags (user_id REFERENCES Users, tag TEXT);
    CREATE VIEW names AS SELECT name FROM users;
    INSERT INTO users (id, name, note, age) VALUES (1, 'Ada', NULL, 36), (2, 'Bo', 'x', 20);
    INSERT INTO orders (user_id, total, code) VALUES (1, 9.5, 'A1');
";

#[tokio::test(flavor = "multi_thread")]
async fn e1303_the_schema_holds_tables_and_views_with_their_columns_and_is_kept() {
    let world = World::new().await;
    world.make("data/shop.db", SHOP);
    let id = world.connection("data/shop.db").await;
    let schema = world.schema(&id, false).await.expect("the schema");

    assert!(schema.server.starts_with("SQLite 3."), "{}", schema.server);
    assert!(!schema.cut);
    assert_eq!(schema.namespaces.len(), 1);
    assert_eq!(schema.namespaces[0].name, "main");
    assert!(schema.namespaces[0].enums.is_empty());
    let names: Vec<&str> = schema.namespaces[0].objects.iter().map(|object| object.name.as_str()).collect();
    // No `sqlite_sequence`, which AUTOINCREMENT made.
    assert_eq!(names, ["names", "orders", "pairs", "tags", "users"]);
    assert_eq!(object(&schema, "names").kind, DataObjectKind::View as i32);
    assert_eq!(object(&schema, "users").kind, DataObjectKind::Table as i32);
    assert!(
        schema.namespaces[0]
            .objects
            .iter()
            .all(|object| !object.has_estimate && object.row_estimate == 0)
    );

    let columns = |name: &str| -> Vec<(String, String, bool, String, u32)> {
        object(&schema, name)
            .columns
            .iter()
            .map(|c| {
                (
                    c.name.clone(),
                    c.r#type.clone(),
                    c.nullable,
                    c.default_value.clone(),
                    c.key_position,
                )
            })
            .collect()
    };
    let owned = |rows: &[(&str, &str, bool, &str, u32)]| -> Vec<(String, String, bool, String, u32)> {
        rows.iter()
            .map(|(name, kind, nullable, default, key)| (name.to_string(), kind.to_string(), *nullable, default.to_string(), *key))
            .collect()
    };
    // The declared type as written, and an empty one.
    assert_eq!(
        columns("users"),
        owned(&[
            ("id", "INTEGER", true, "", 1),
            ("name", "TEXT", false, "", 0),
            ("note", "", true, "", 0),
            ("age", "INT", true, "0", 0),
        ])
    );
    // A generated column, and the positions of a composite key.
    assert_eq!(
        columns("pairs"),
        owned(&[
            ("b", "TEXT", false, "", 2),
            ("a", "INTEGER", false, "", 1),
            ("twice", "INTEGER", true, "", 0)
        ])
    );
    assert_eq!(columns("names"), owned(&[("name", "TEXT", true, "", 0)]));

    // Kept: a table made since shows only on refresh.
    world.make("data/shop.db", "CREATE TABLE later (x);");
    let kept = world.schema(&id, false).await.expect("the kept schema");
    assert_eq!(kept, schema);
    let fresh = world.schema(&id, true).await.expect("a fresh schema");
    assert!(fresh.namespaces[0].objects.iter().any(|object| object.name == "later"));
    world.end().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1303_the_structure_has_keys_both_ways_indexes_triggers_and_the_create() {
    let world = World::new().await;
    world.make("shop.db", SHOP);
    let id = world.connection("shop.db").await;
    world.schema(&id, false).await.expect("the schema");

    let fk = pb::DataForeignKey {
        name: String::new(),
        from_namespace: "main".into(),
        from_name: "orders".into(),
        from_columns: vec!["user_id".into()],
        to_namespace: "main".into(),
        to_name: "users".into(),
        to_columns: vec!["id".into()],
        on_update: "SET NULL".into(),
        on_delete: "CASCADE".into(),
    };
    // `REFERENCES Users` with no column: the kept name and its key.
    let tag_fk = pb::DataForeignKey {
        from_name: "tags".into(),
        from_columns: vec!["user_id".into()],
        on_update: "NO ACTION".into(),
        on_delete: "NO ACTION".into(),
        ..fk.clone()
    };

    let orders = world.structure(&id, "main", "orders").await.expect("orders");
    assert_eq!(orders.object.as_ref().map(|object| object.name.as_str()), Some("orders"));
    assert_eq!(orders.primary_key_name, "");
    assert_eq!(orders.keys_out, std::slice::from_ref(&fk));
    assert!(orders.keys_in.is_empty());
    assert_eq!(
        orders.indexes,
        [
            pb::DataIndex {
                name: "orders_by_total".into(),
                definition: "CREATE INDEX orders_by_total ON orders (total DESC)".into(),
                unique: false,
                primary: false,
            },
            // The automatic index of UNIQUE has no `sql`.
            pb::DataIndex {
                name: "sqlite_autoindex_orders_1".into(),
                definition: String::new(),
                unique: true,
                primary: false,
            },
        ]
    );
    assert_eq!(
        orders.triggers,
        [pb::DataNamedText {
            name: "orders_touch".into(),
            definition: "CREATE TRIGGER orders_touch AFTER INSERT ON orders BEGIN SELECT 1; END".into(),
        }]
    );
    assert!(orders.definition.starts_with("CREATE TABLE orders ("), "{}", orders.definition);
    assert!(orders.checks.is_empty() && orders.policies.is_empty());
    assert!(!orders.row_security && !orders.row_security_forced && !orders.has_size);

    let users = world.structure(&id, "main", "users").await.expect("users");
    assert!(users.keys_out.is_empty());
    assert_eq!(users.keys_in, [fk, tag_fk]);
    assert!(users.indexes.is_empty(), "an INTEGER PRIMARY KEY is the rowid: {:?}", users.indexes);

    let pairs = world.structure(&id, "main", "pairs").await.expect("pairs");
    assert_eq!(pairs.indexes.len(), 1);
    assert!(pairs.indexes[0].primary && pairs.indexes[0].unique && pairs.indexes[0].definition.is_empty());

    let names = world.structure(&id, "main", "names").await.expect("the view");
    assert_eq!(names.definition, "CREATE VIEW names AS SELECT name FROM users");
    assert!(names.indexes.is_empty() && names.keys_out.is_empty());

    for (namespace, name) in [("main", "nope"), ("public", "users")] {
        let error = world.structure(&id, namespace, name).await.expect_err("not in the schema");
        assert_eq!(
            (error.code, error.message),
            (
                ErrorCode::NotFound as i32,
                format!("No table {namespace}.{name}. Refresh the schema.")
            )
        );
    }
    world.end().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1303_rows_come_in_key_order_or_rowid_order_by_pages() {
    let world = World::new().await;
    let mut sql = String::from(
        "CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT, age INT);
         CREATE TABLE log (line TEXT);
         CREATE TABLE pairs (b TEXT, a INTEGER, PRIMARY KEY (a, b)) WITHOUT ROWID;
         CREATE VIEW ages AS SELECT age FROM users;
         INSERT INTO pairs VALUES ('x', 2), ('z', 1), ('y', 1);
         INSERT INTO log VALUES ('c'), ('a'), ('b');",
    );
    // The keys in reverse, so that the file's order is not the key's.
    for id in (1..=450).rev() {
        sql.push_str(&format!("INSERT INTO users VALUES ({id}, 'u{id}', {});", id % 3));
    }
    world.make("app.db", &sql);
    let id = world.connection("app.db").await;
    world.schema(&id, false).await.expect("the schema");

    let ids = |from: usize, to: usize| -> Vec<String> { (from..=to).map(|n| n.to_string()).collect() };
    let page = world.rows(world.rows_body(&id, "users")).await.expect("page 1");
    assert_eq!(
        page.columns,
        [("id", "INTEGER"), ("name", "TEXT"), ("age", "INT")]
            .map(|(name, kind)| pb::DataResultColumn {
                name: name.into(),
                r#type: kind.into(),
            })
            .to_vec()
    );
    assert_eq!(column_of(&page, 0), ids(1, DATA_PAGE_ROWS));
    assert!(page.more);
    assert!(page.tag.is_empty());
    let second = world
        .rows(pb::ReadDataRows {
            offset: 200,
            ..world.rows_body(&id, "users")
        })
        .await
        .expect("page 2");
    assert_eq!(column_of(&second, 0), ids(201, 400));
    assert!(second.more);
    let last = world
        .rows(pb::ReadDataRows {
            offset: 400,
            ..world.rows_body(&id, "users")
        })
        .await
        .expect("page 3");
    assert_eq!(column_of(&last, 0), ids(401, 450));
    assert!(!last.more);

    // A sort, with the key as the tie-break.
    let sorted = world
        .rows(pb::ReadDataRows {
            sort_column: "age".into(),
            descending: true,
            ..world.rows_body(&id, "users")
        })
        .await
        .expect("sorted");
    let twos: Vec<String> = (1..=450).filter(|n| n % 3 == 2).take(5).map(|n| n.to_string()).collect();
    assert_eq!(column_of(&sorted, 0)[..5], twos[..]);
    // 150 rows have the age 2, then the age 1 comes.
    let ages = column_of(&sorted, 2);
    assert!(ages[..150].iter().all(|age| age == "2") && ages[150..].iter().all(|age| age == "1"));
    assert_eq!(column_of(&sorted, 0)[150], "1");

    // No key: the rowid's order. WITHOUT ROWID: the key's order.
    let log = world.rows(world.rows_body(&id, "log")).await.expect("log");
    assert_eq!(column_of(&log, 0), ["c", "a", "b"]);
    let pairs = world.rows(world.rows_body(&id, "pairs")).await.expect("pairs");
    assert_eq!(column_of(&pairs, 1), ["1", "1", "2"]);
    assert_eq!(column_of(&pairs, 0), ["y", "z", "x"]);
    // A view: its rows, with no order asked.
    let ages = world.rows(world.rows_body(&id, "ages")).await.expect("the view");
    assert_eq!(ages.rows.len(), DATA_PAGE_ROWS);

    // Names that are not in the schema.
    let error = world.rows(world.rows_body(&id, "nope")).await.expect_err("no table");
    assert_eq!(
        (error.code, error.message.as_str()),
        (ErrorCode::NotFound as i32, "No table main.nope. Refresh the schema.")
    );
    let bad_sort = world
        .rows(pb::ReadDataRows {
            sort_column: "nope".into(),
            ..world.rows_body(&id, "users")
        })
        .await
        .expect_err("no column");
    assert_eq!(bad_sort.code, ErrorCode::InvalidArgument as i32);
    let bad_filter = world
        .rows(pb::ReadDataRows {
            filters: vec![filter("nope", DataFilterOp::IsNull, "")],
            ..world.rows_body(&id, "users")
        })
        .await
        .expect_err("no column");
    assert_eq!(bad_filter.code, ErrorCode::InvalidArgument as i32);
    world.end().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1303_every_filter_op_and_null_against_an_empty_text() {
    let world = World::new().await;
    world.make(
        "items.sqlite",
        "CREATE TABLE items (id INTEGER PRIMARY KEY, n INTEGER, label TEXT);
         INSERT INTO items VALUES (1, 42, 'Apple pie'), (2, 7, 'apple'), (3, 100, ''), (4, NULL, NULL), (5, 42, 'Banana');",
    );
    let id = world.connection("items.sqlite").await;
    world.schema(&id, false).await.expect("the schema");
    let find = |filters: Vec<pb::DataFilter>| {
        let world = &world;
        let id = id.clone();
        async move {
            let result = world
                .rows(pb::ReadDataRows {
                    filters,
                    ..world.rows_body(&id, "items")
                })
                .await
                .expect("rows");
            column_of(&result, 0)
        }
    };
    // An integer column filtered by the text "42" finds 42.
    assert_eq!(find(vec![filter("n", DataFilterOp::Equal, "42")]).await, ["1", "5"]);
    assert_eq!(find(vec![filter("n", DataFilterOp::NotEqual, "42")]).await, ["2", "3"]);
    assert_eq!(find(vec![filter("n", DataFilterOp::Less, "42")]).await, ["2"]);
    assert_eq!(find(vec![filter("n", DataFilterOp::Greater, "42")]).await, ["3"]);
    assert_eq!(find(vec![filter("label", DataFilterOp::Contains, "APPLE")]).await, ["1", "2"]);
    assert_eq!(find(vec![filter("label", DataFilterOp::StartsWith, "Ban")]).await, ["5"]);
    assert_eq!(find(vec![filter("label", DataFilterOp::StartsWith, "apple")]).await, ["2"]);
    assert_eq!(find(vec![filter("label", DataFilterOp::IsNull, "ignored")]).await, ["4"]);
    assert_eq!(find(vec![filter("label", DataFilterOp::NotNull, "")]).await, ["1", "2", "3", "5"]);
    // An empty text is not NULL.
    assert_eq!(find(vec![filter("label", DataFilterOp::Equal, "")]).await, ["3"]);
    // Filters are joined by AND.
    assert_eq!(
        find(vec![
            filter("n", DataFilterOp::Equal, "42"),
            filter("label", DataFilterOp::Contains, "pie")
        ])
        .await,
        ["1"]
    );
    let page = world.rows(world.rows_body(&id, "items")).await.expect("all");
    let nulls: Vec<(bool, &str)> = page
        .rows
        .iter()
        .map(|row| (row.cells[2].is_null, row.cells[2].text.as_str()))
        .collect();
    assert_eq!(nulls[2], (false, ""));
    assert_eq!(nulls[3], (true, ""));
    world.end().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1303_filter_values_are_bound_and_names_quoted() {
    let world = World::new().await;
    world.make(
        "app.db",
        "CREATE TABLE people (id INTEGER PRIMARY KEY, name TEXT);
         INSERT INTO people (name) VALUES ('O''Brien'), ('say \"hi\"'), ('''; DROP TABLE people; --'), ('plain');
         CREATE TABLE \"we\"\"ird\" (\"co\"\"l\" TEXT PRIMARY KEY);
         INSERT INTO \"we\"\"ird\" VALUES ('it');",
    );
    let id = world.connection("app.db").await;
    world.schema(&id, false).await.expect("the schema");
    for (value, expected) in [("O'Brien", "1"), ("say \"hi\"", "2"), ("'; DROP TABLE people; --", "3")] {
        let result = world
            .rows(pb::ReadDataRows {
                filters: vec![filter("name", DataFilterOp::Equal, value)],
                ..world.rows_body(&id, "people")
            })
            .await
            .expect("rows");
        assert_eq!(column_of(&result, 0), [expected], "{value}");
    }
    let quoted = world
        .rows(pb::ReadDataRows {
            filters: vec![filter("name", DataFilterOp::Contains, "'")],
            ..world.rows_body(&id, "people")
        })
        .await
        .expect("rows");
    assert_eq!(column_of(&quoted, 0), ["1", "3"]);
    // The table is still there, whole.
    let fresh = world.schema(&id, true).await.expect("the schema");
    assert!(fresh.namespaces[0].objects.iter().any(|object| object.name == "people"));
    let all = world.rows(world.rows_body(&id, "people")).await.expect("rows");
    assert_eq!(all.rows.len(), 4);
    // A table and a column whose names hold a `"`.
    let weird = world
        .rows(pb::ReadDataRows {
            filters: vec![filter("co\"l", DataFilterOp::Equal, "it")],
            sort_column: "co\"l".into(),
            ..world.rows_body(&id, "we\"ird")
        })
        .await
        .expect("rows");
    assert_eq!(column_of(&weird, 0), ["it"]);
    let cell = world.cell(&id, "we\"ird", "co\"l", &["it"]).await.expect("a cell");
    assert_eq!(column_of(&cell, 0), ["it"]);
    world.end().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1303_values_and_cut_cells_with_their_bytes_and_the_full_cell() {
    let world = World::new().await;
    let blob: String = (0..5000).map(|n| format!("{:02x}", n % 256)).collect();
    // 1 + 2 × 5000 bytes: a cut at 4096 falls inside an `é`.
    let long = format!("a{}", "é".repeat(5000));
    world.make(
        "app.db",
        &format!(
            "CREATE TABLE v (id INTEGER PRIMARY KEY, x);
             CREATE TABLE log (line TEXT);
             INSERT INTO v VALUES (1, x'{blob}'), (2, '{long}'), (3, 1.0), (4, 0.1), (5, 1e300), (6, -7),
                 (7, CAST(x'61ff62' AS TEXT)), (8, NULL), (9, '');"
        ),
    );
    let id = world.connection("app.db").await;
    world.schema(&id, false).await.expect("the schema");
    let page = world.rows(world.rows_body(&id, "v")).await.expect("rows");
    let cells: Vec<&pb::DataCell> = page.rows.iter().map(|row| &row.cells[1]).collect();

    let half = DATA_CELL_MAX_BYTES / 2;
    assert_eq!(cells[0].text, format!("x'{}'", &blob[..half * 2]));
    assert!(cells[0].cut);
    assert_eq!(cells[0].bytes, 5000);

    assert_eq!(cells[1].text, format!("a{}", "é".repeat((DATA_CELL_MAX_BYTES - 1) / 2)));
    assert!(cells[1].text.len() <= DATA_CELL_MAX_BYTES);
    assert!(cells[1].cut);
    assert_eq!(cells[1].bytes, long.len() as u64);

    let plain: Vec<(&str, bool, u64)> = cells[2..]
        .iter()
        .map(|cell| (cell.text.as_str(), cell.is_null, cell.bytes))
        .collect();
    assert_eq!(
        plain,
        [
            ("1.0", false, 3),
            ("0.1", false, 3),
            ("1e300", false, 5),
            ("-7", false, 2),
            ("a\u{fffd}b", false, 3),
            ("", true, 0),
            ("", false, 0)
        ]
    );
    assert!(cells[2..].iter().all(|cell| !cell.cut));

    // The full cell, on a click.
    let full = world.cell(&id, "v", "x", &["2"]).await.expect("the full text");
    assert_eq!(full.columns.len(), 1);
    assert_eq!(full.columns[0].name, "x");
    assert_eq!(full.rows.len(), 1);
    assert_eq!(full.rows[0].cells[0].text, long);
    assert!(!full.rows[0].cells[0].cut);
    let blob_full = world.cell(&id, "v", "x", &["1"]).await.expect("the full blob");
    assert_eq!(blob_full.rows[0].cells[0].text, format!("x'{blob}'"));
    assert!(!blob_full.rows[0].cells[0].cut);
    // A row that is gone: no row.
    let gone = world.cell(&id, "v", "x", &["99"]).await.expect("no row");
    assert!(gone.rows.is_empty() && gone.error.is_none());

    let no_key = world.cell(&id, "log", "line", &["1"]).await.expect_err("no key");
    assert_eq!(
        (no_key.code, no_key.message.as_str()),
        (ErrorCode::FailedPrecondition as i32, "This table has no primary key.")
    );
    let count = world.cell(&id, "v", "x", &["1", "2"]).await.expect_err("two texts for one key");
    assert_eq!(count.code, ErrorCode::InvalidArgument as i32);
    let column = world.cell(&id, "v", "nope", &["1"]).await.expect_err("no column");
    assert_eq!(column.code, ErrorCode::InvalidArgument as i32);
    world.end().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1303_a_page_of_wide_rows_stops_before_the_frame_limit() {
    let world = World::new().await;
    world.make(
        "wide.db",
        "CREATE TABLE wide (id INTEGER PRIMARY KEY, body TEXT);
         WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 300)
         INSERT INTO wide SELECT i, replace(hex(zeroblob(2500)), '0', 'w') FROM n;",
    );
    let id = world.connection("wide.db").await;
    world.schema(&id, false).await.expect("the schema");
    let first = world.rows(world.rows_body(&id, "wide")).await.expect("page 1");
    assert!(first.error.is_none());
    assert!(first.more);
    assert!(
        !first.rows.is_empty() && first.rows.len() < DATA_PAGE_ROWS,
        "{} rows",
        first.rows.len()
    );
    // The encoded rows, each in its field of `DataResult`.
    let rows_bytes: usize = first
        .rows
        .iter()
        .map(|row| 1 + prost::length_delimiter_len(row.encoded_len()) + row.encoded_len())
        .sum();
    assert!(rows_bytes <= DATA_RESULT_BYTES, "{rows_bytes}");
    assert!(rows_bytes + 4200 > DATA_RESULT_BYTES, "one more row would fit: {rows_bytes}");
    assert!(first.rows.iter().all(|row| row.cells[1].cut && row.cells[1].bytes == 5000));
    // The next page starts at the rows received.
    let received = first.rows.len();
    let next = world
        .rows(pb::ReadDataRows {
            offset: received as u64,
            ..world.rows_body(&id, "wide")
        })
        .await
        .expect("page 2");
    assert_eq!(column_of(&next, 0)[0], (received + 1).to_string());
    world.end().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1303_the_console_reads_and_refuses_writes_and_a_second_statement() {
    let world = World::new().await;
    world.make("shop.db", SHOP);
    world.make("other.db", "CREATE TABLE z (v); INSERT INTO z VALUES (42);");
    let id = world.connection("shop.db").await;
    let file = world.ws.join("shop.db");
    let before = std::fs::read(&file).expect("the file");
    let files_before = files_of(&world.ws);

    let read = world.query(&id, "SELECT id, name FROM users ORDER BY id").await.expect("rows");
    let names: Vec<&str> = read.columns.iter().map(|column| column.name.as_str()).collect();
    assert_eq!(names, ["id", "name"]);
    let types: Vec<&str> = read.columns.iter().map(|column| column.r#type.as_str()).collect();
    assert_eq!(types, ["INTEGER", "TEXT"]);
    let counted = world.query(&id, "SELECT count(*) AS n, note FROM users").await.expect("a count");
    let types: Vec<&str> = counted.columns.iter().map(|column| column.r#type.as_str()).collect();
    assert_eq!(types, ["", ""], "an expression and a column declared with no type have none");
    assert_eq!(column_of(&read, 1), ["Ada", "Bo"]);
    assert_eq!(read.tag, "SELECT 2");
    assert!(!read.more);
    let empty = world
        .query(&id, "  -- a comment\nselect * from users where id > 9;  /* done */ ")
        .await
        .expect("no rows");
    assert_eq!(empty.tag, "SELECT 0");
    assert_eq!(empty.columns.len(), 4);
    let pragma = world.query(&id, "PRAGMA user_version").await.expect("a pragma");
    assert_eq!((pragma.tag.as_str(), column_of(&pragma, 0)), ("SELECT 1", vec!["0".to_string()]));
    let capped = world
        .query(
            &id,
            "WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c LIMIT 1500) SELECT x FROM c",
        )
        .await
        .expect("rows");
    assert_eq!(capped.rows.len(), DATA_QUERY_ROWS_MAX);
    assert!(capped.more);
    assert_eq!(capped.tag, format!("SELECT {DATA_QUERY_ROWS_MAX}"));

    for sql in ["SELECT 1; SELECT 2", "SELECT 1; garbage", "select 1;\n-- next\nselect 2"] {
        let error = world.query(&id, sql).await.expect_err("two statements");
        assert_eq!(
            (error.code, error.message.as_str()),
            (ErrorCode::InvalidArgument as i32, "Run one statement at a time."),
            "{sql}"
        );
    }

    let other = world.ws.join("other.db");
    let writes = [
        "INSERT INTO users (name) VALUES ('Eve')".to_string(),
        "CREATE TABLE more (x)".to_string(),
        "DELETE FROM users".to_string(),
        "PRAGMA user_version = 3".to_string(),
        "PRAGMA journal_mode = WAL".to_string(),
        format!("ATTACH '{}' AS o", other.display()),
        format!("  /* x */ attach database '{}' AS o", other.display()),
        format!("VACUUM INTO '{}'", world.ws.join("copy.db").display()),
        "VACUUM".to_string(),
        "ANALYZE".to_string(),
        "CREATE TEMP TABLE t (x)".to_string(),
    ];
    for sql in &writes {
        let result = world.query(&id, sql).await.expect("a statement error");
        let error = statement_error(&result);
        assert_eq!((error.message.as_str(), error.code.as_str()), (READ_ONLY, "8"), "{sql}");
    }
    // `query_only` turned off by a statement holds only for that statement.
    world.query(&id, "PRAGMA query_only = OFF").await.expect("a pragma");
    let after = world.query(&id, "INSERT INTO users (name) VALUES ('Eve')").await.expect("an error");
    assert_eq!(statement_error(&after).message, READ_ONLY);
    let other_rows = world.query(&id, "SELECT * FROM o.z").await.expect("an error");
    assert!(statement_error(&other_rows).message.contains("no such table"), "{other_rows:?}");
    // A transaction ends with its run.
    let begin = world.query(&id, "BEGIN").await.expect("begin");
    assert_eq!(begin.tag, "BEGIN");
    assert!(begin.columns.is_empty() && begin.error.is_none());
    let next = world.query(&id, "SELECT count(*) FROM users").await.expect("rows");
    assert_eq!(column_of(&next, 0), ["2"]);

    let syntax = world.query(&id, "SELEC 1").await.expect("a statement error");
    let error = statement_error(&syntax);
    assert!(error.message.contains("syntax error"), "{error:?}");
    assert_eq!(error.code, "1");
    let missing = world.query(&id, "SELECT nope FROM users").await.expect("a statement error");
    assert_eq!(statement_error(&missing).message, "no such column: nope");

    // The file's bytes did not change, and no file was made.
    assert_eq!(std::fs::read(&file).expect("the file"), before);
    assert_eq!(files_of(&world.ws), files_before);
    world.end().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1303_stop_data_run_stops_a_long_query() {
    let world = World::new().await;
    world.make("app.db", "CREATE TABLE t (x);");
    let id = world.connection("app.db").await;
    let run_id = new_id();
    let started = Instant::now();
    let (result, ()) = tokio::join!(world.result(world.query_body(&id, &run_id, ENDLESS)), async {
        tokio::time::sleep(Duration::from_millis(500)).await;
        let stop = world.w.run(Body::StopDataRun(pb::StopDataRun { run_id: run_id.clone() })).await;
        assert!(matches!(stop, Ok(Outcome::Done(_))), "{stop:?}");
    });
    let result = result.expect("a statement error");
    let error = statement_error(&result);
    assert_eq!((error.message.as_str(), error.code.as_str()), ("Stopped.", "9"));
    assert!(started.elapsed() < Duration::from_secs(10), "{:?}", started.elapsed());
    assert!(result.elapsed_ms >= 400, "{}", result.elapsed_ms);
    // The run left the register, and the connection serves the next run.
    let again = world.query(&id, "SELECT 1").await.expect("rows");
    assert_eq!(column_of(&again, 0), ["1"]);
    let late = world.w.run(Body::StopDataRun(pb::StopDataRun { run_id })).await;
    assert!(matches!(late, Ok(Outcome::Done(_))));
    world.end().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1303_a_wal_file_that_another_connection_writes_can_be_read() {
    let world = World::new().await;
    let writer = Connection::open(world.ws.join("live.db")).expect("the writer");
    writer
        .query_row("PRAGMA journal_mode = WAL", [], |row| row.get::<_, String>(0))
        .expect("WAL");
    writer
        .execute_batch(
            "PRAGMA wal_autocheckpoint = 0;
             CREATE TABLE events (id INTEGER PRIMARY KEY, what TEXT);
             INSERT INTO events (what) VALUES ('one'), ('two');
             BEGIN IMMEDIATE;
             INSERT INTO events (what) VALUES ('not yet');",
        )
        .expect("the writer's work");
    let id = world.connection("live.db").await;
    world.schema(&id, false).await.expect("the schema while a writer holds the lock");
    let page = world.rows(world.rows_body(&id, "events")).await.expect("rows");
    assert_eq!(column_of(&page, 1), ["one", "two"]);
    writer.execute_batch("COMMIT").expect("commit");
    let page = world.rows(world.rows_body(&id, "events")).await.expect("rows");
    assert_eq!(column_of(&page, 1), ["one", "two", "not yet"]);
    drop(writer);
    world.end().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1303_a_link_out_of_the_workspace_and_a_file_that_is_not_a_database_are_refused() {
    let world = World::new().await;
    world.make("app.db", "CREATE TABLE t (x);");
    let id = world.connection("app.db").await;
    // The file becomes a link to a database outside the workspace.
    let outside = world.w.top.join("outside.db");
    Connection::open(&outside)
        .expect("outside")
        .execute_batch("CREATE TABLE secret (x); INSERT INTO secret VALUES ('no');")
        .expect("outside");
    std::fs::remove_file(world.ws.join("app.db")).expect("remove");
    std::os::unix::fs::symlink(&outside, world.ws.join("app.db")).expect("a link");
    let error = world.schema(&id, false).await.expect_err("refused");
    assert_eq!(error.code, ErrorCode::ToolFailed as i32);
    assert_eq!(error.message, "Could not connect to app.db: the path is not inside the workspace.");

    // The first bytes of SQLite and nothing else.
    let mut bytes = b"SQLite format 3\0".to_vec();
    bytes.extend_from_slice(&[0; 84]);
    std::fs::write(world.ws.join("bad.db"), bytes).expect("write");
    let bad = world.connection("bad.db").await;
    let error = world.schema(&bad, false).await.expect_err("not a database");
    assert_eq!(error.code, ErrorCode::ToolFailed as i32);
    assert_eq!(error.message, "Could not connect to bad.db: file is not a database.");
    world.end().await;
}
