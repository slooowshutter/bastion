import BastionKit
import Foundation

/// Local syntax examples from testing-ui's SQL console. None are commands.
enum DataDialect: String, CaseIterable {
    case postgres, mysql, sqlite, sqlserver, bigquery, snowflake, clickhouse, duckdb

    struct Info {
        let name: String
        let quote: String
        let types: [String]
        let sample: String
        let additions: [(syntax: String, note: String)]
    }

    var info: Info {
        switch self {
        case .postgres:
            Info(name: "PostgreSQL", quote: "\"name\"",
                 types: ["uuid", "text", "integer", "bigint", "numeric", "boolean", "date", "timestamptz", "jsonb", "vector"],
                 sample: "SELECT f.name, count(*) FILTER (WHERE fm.role = 'admin') AS admins\nFROM fights f\nJOIN fight_members fm ON fm.fight_id = f.id\nWHERE f.settings->>'visibility' = 'link'\nGROUP BY f.name;",
                 additions: [
                    ("::date", "A cast"),
                    ("->>", "A JSON field, as text"),
                    ("RETURNING *", "The rows a write changed"),
                    ("ON CONFLICT (user_id, day) DO UPDATE", "An upsert on the primary key")
                 ])
        case .mysql:
            Info(name: "MySQL", quote: "`name`",
                 types: ["CHAR(36)", "VARCHAR(255)", "INT", "BIGINT", "DECIMAL(9,1)", "TINYINT(1)", "DATE", "DATETIME", "JSON"],
                 sample: "SELECT `name`, COUNT(*) AS `members`\nFROM `fights` f\nJOIN `fight_members` fm ON fm.`fight_id` = f.`id`\nGROUP BY `name`\nLIMIT 0, 20;",
                 additions: [
                    ("LIMIT 200, 50", "Offset first, then the count"),
                    ("ON DUPLICATE KEY UPDATE steps = VALUES(steps)", "An upsert"),
                    ("`fight_members`", "Backticks quote a name")
                 ])
        case .sqlite:
            Info(name: "SQLite", quote: "\"name\"",
                 types: ["INTEGER", "TEXT", "REAL", "BLOB", "NUMERIC"],
                 sample: "SELECT name, count(*) AS members\nFROM fights f\nJOIN fight_members fm ON fm.fight_id = f.id\nWHERE f.ends_at > datetime('now')\nGROUP BY name;",
                 additions: [
                    ("PRAGMA table_info(fights)", "The columns of a table"),
                    ("PRAGMA foreign_keys = ON", "Foreign keys are off by default"),
                    ("date('now', '-14 days')", "Dates are text, changed by modifiers")
                 ])
        case .sqlserver:
            Info(name: "SQL Server", quote: "[name]",
                 types: ["UNIQUEIDENTIFIER", "NVARCHAR(MAX)", "INT", "BIGINT", "DECIMAL(9,1)", "BIT", "DATE", "DATETIMEOFFSET"],
                 sample: "SELECT TOP (20) f.[name], COUNT(*) AS members\nFROM dbo.[fights] AS f\nJOIN dbo.[fight_members] AS fm ON fm.[fight_id] = f.[id]\nGROUP BY f.[name]\nORDER BY members DESC;",
                 additions: [
                    ("SELECT TOP (20)", "The first rows, instead of LIMIT"),
                    ("OUTPUT inserted.*", "The rows a write changed"),
                    ("[fight_members]", "Brackets quote a name")
                 ])
        case .bigquery:
            Info(name: "BigQuery", quote: "`project.dataset.table`",
                 types: ["STRING", "INT64", "FLOAT64", "NUMERIC", "BOOL", "DATE", "TIMESTAMP", "STRUCT", "ARRAY", "JSON"],
                 sample: "SELECT event_name, COUNT(*) AS events\nFROM `fitfight-analytics.product.events`\nWHERE DATE(event_timestamp) BETWEEN '2026-11-01' AND '2026-11-15'\nGROUP BY event_name\nORDER BY events DESC;",
                 additions: [
                    ("`fitfight-analytics.product.events`", "Project, dataset and table, in backticks"),
                    ("UNNEST(params) AS p", "A repeated field as rows"),
                    ("QUALIFY ROW_NUMBER() OVER (...) = 1", "Filters on a window function"),
                    ("WHERE DATE(event_timestamp) >= '2026-11-01'", "Limits the scan to those partitions")
                 ])
        case .snowflake:
            Info(name: "Snowflake", quote: "\"name\"",
                 types: ["VARCHAR", "NUMBER(38,0)", "FLOAT", "BOOLEAN", "DATE", "TIMESTAMP_TZ", "VARIANT", "OBJECT", "ARRAY"],
                 sample: "SELECT e.payload:device:os::string AS os, COUNT(*) AS events\nFROM FITFIGHT.PRODUCT.EVENTS e\nWHERE e.EVENT_DATE >= DATEADD(day, -14, CURRENT_DATE)\nGROUP BY os;",
                 additions: [
                    ("payload:device:os::string", "A path inside a VARIANT, then a cast"),
                    ("QUALIFY ROW_NUMBER() OVER (...) = 1", "Filters on a window function"),
                    ("AT(OFFSET => -3600)", "The table as it was an hour ago")
                 ])
        case .clickhouse:
            Info(name: "ClickHouse", quote: "`name`",
                 types: ["UUID", "String", "LowCardinality(String)", "UInt32", "Int64", "Float64", "Date", "DateTime64(3)", "Array(String)", "Nullable(String)"],
                 sample: "SELECT event_name, count() AS events\nFROM product.events FINAL\nPREWHERE event_date >= today() - 14\nGROUP BY event_name\nORDER BY events DESC\nLIMIT 10;",
                 additions: [
                    ("FINAL", "Merges rows of a ReplacingMergeTree before reading"),
                    ("PREWHERE event_date >= today() - 14", "Reads that column first, then the rest"),
                    ("SETTINGS max_bytes_to_read = 10000000000", "The cost cap, sent with the query")
                 ])
        case .duckdb:
            Info(name: "DuckDB", quote: "\"name\"",
                 types: ["UUID", "VARCHAR", "INTEGER", "BIGINT", "DOUBLE", "BOOLEAN", "DATE", "TIMESTAMPTZ", "STRUCT", "LIST", "MAP"],
                 sample: "FROM 'exports/2026/11/daily-totals-*.parquet'\nSELECT * EXCLUDE (updated_at)\nWHERE steps > 20000\nORDER BY ALL;",
                 additions: [
                    ("FROM 'exports/*.parquet'", "A file is a table"),
                    ("SELECT * EXCLUDE (raw, embedding)", "Every column but these"),
                    ("GROUP BY ALL", "Groups by every column that is not an aggregate")
                 ])
        }
    }
}

struct DataDialectSource: Equatable {
    let owner: ObjectIdentifier
    let grid: UUID
    let revision: UUID
    let active: DataDialect
    let server: String
    let production: Bool

    @MainActor init?(_ model: DataModel) {
        guard model.page == .console, model.currentDiscovery,
              model.currentNavigation(grid: model.gridID, revision: model.structureID),
              let selected = model.selected else { return nil }
        switch selected.kind {
        case .postgres: active = .postgres
        case .sqlite: active = .sqlite
        default: return nil
        }
        owner = ObjectIdentifier(model)
        grid = model.gridID
        revision = model.structureID
        server = model.schema?.server ?? ""
        production = selected.tag == .production
    }

    var label: String {
        if server.isEmpty { return active.info.name }
        return server.hasPrefix(active.info.name) ? server : active.info.name + " · " + server
    }

    var choices: [DataDialect] { [active] + DataDialect.allCases.filter { $0 != active } }
}

struct DataDialectVisit: Identifiable {
    let id = UUID()
    let source: DataDialectSource
    let dialect: DataDialect
    let selection: NSRange
    let document: UUID

    var reason: String {
        "Run and Explain are off. This \(dialect.info.name) preview has no connection. The live console uses \(source.active.info.name)."
    }
}
