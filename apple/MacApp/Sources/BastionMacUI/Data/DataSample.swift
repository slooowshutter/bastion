import BastionKit
import Foundation

/// FitFight in the fixture dock. Opening a page and clicking through the
/// fixture use the same in-memory tables. Neither path contacts a host.
@MainActor
enum DataSample {
    static let local = BNDataConnection.with {
        $0.connectionID = "0000000000000001"
        $0.name = "fitfight"
        $0.kind = .postgres
        $0.tag = .local
        $0.address = "postgres://postgres@127.0.0.1:54322/fitfight"
        $0.sources = [source(".env.local", "DATABASE_URL"), source("supabase/config.toml")]
    }
    static let preview = BNDataConnection.with {
        $0.connectionID = "0000000000000002"
        $0.name = "fitfight_preview"
        $0.kind = .postgres
        $0.tag = .remote
        $0.address = "postgres://reader@ep-preview.neon.tech:5432/fitfight_preview"
        $0.sources = [source(".env.development", "POSTGRES_URL")]
    }
    static let production = BNDataConnection.with {
        $0.connectionID = "0000000000000003"
        $0.name = "fitfight"
        $0.kind = .postgres
        $0.tag = .production
        $0.address = "postgres://reader@db.fitfight.supabase.co:5432/fitfight"
        $0.sources = [source(".env.production", "DIRECT_URL")]
    }
    static let sqlite = BNDataConnection.with {
        $0.connectionID = "0000000000000004"
        $0.name = "activities.sqlite"
        $0.kind = .sqlite
        $0.tag = .local
        $0.address = "data/activities.sqlite"
        $0.sources = [source($0.address)]
    }
    static let connections = [local, preview, production, sqlite]

    private static func source(_ path: String, _ key: String = "") -> BNDataSource {
        BNDataSource.with {
            $0.path = path
            $0.key = key
        }
    }

    private static func column(
        _ name: String, _ type: String, key: UInt32 = 0, nullable: Bool = false, initial: String = "", comment: String = ""
    ) -> BNDataColumn {
        BNDataColumn.with {
            $0.name = name
            $0.type = type
            $0.keyPosition = key
            $0.nullable = nullable
            $0.defaultValue = initial
            $0.comment = comment
        }
    }

    private static func table(
        _ name: String, _ estimate: UInt64?, _ columns: [BNDataColumn], kind: BNDataObjectKind = .table, comment: String = ""
    ) -> BNDataObject {
        BNDataObject.with {
            $0.name = name
            $0.columns = columns
            $0.kind = kind
            $0.comment = comment
            $0.hasEstimate_p = estimate != nil
            $0.rowEstimate = estimate ?? 0
        }
    }

    static let profiles = table("profiles", 240, [
        column("id", "uuid", key: 1), column("username", "text", comment: "Unique, lowercase, shown in standings"),
        column("display_name", "text", nullable: true), column("avatar_url", "text", nullable: true),
        column("bio", "text", nullable: true), column("city", "text", nullable: true),
        column("time_zone", "text", initial: "'Europe/Paris'::text"), column("club", "text", nullable: true),
        column("strava_connected", "boolean", initial: "false"), column("preferences", "jsonb", initial: "'{}'::jsonb"),
        column("created_at", "timestamptz", initial: "now()"), column("updated_at", "timestamptz", initial: "now()"),
    ], comment: "One row per person, made by the auth trigger at sign up.")

    static let fights = table("fights", 64, [
        column("id", "uuid", key: 1, initial: "gen_random_uuid()"), column("name", "text", nullable: true),
        column("status", "fight_status", initial: "'draft'::fight_status"),
        column("metric", "fight_metric", initial: "'steps'::fight_metric"),
        column("goal", "integer", nullable: true, comment: "Daily goal. Without a goal the most steps wins."),
        column("sport", "text", nullable: true), column("time_zone", "text", initial: "'Europe/Paris'::text"),
        column("starts_at", "timestamptz"), column("ends_at", "timestamptz"), column("loser_action", "text", nullable: true),
        column("settings", "jsonb", initial: "'{}'::jsonb"), column("created_by", "uuid"),
        column("created_at", "timestamptz", initial: "now()"),
    ], comment: "A challenge between friends, with its rule and its dates.")

    private static let objects = [
        profiles, fights,
        table("fight_members", 612, [
            column("fight_id", "uuid", key: 1), column("user_id", "uuid", key: 2), column("role", "member_role"),
        ]),
        table("strava_athletes", 181, [column("athlete_id", "bigint", key: 1), column("user_id", "uuid")]),
        table("strava_activities", 48_210, [column("id", "bigint", key: 1), column("name", "text"), column("steps", "integer")]),
        table("daily_totals", 21_904, [
            column("user_id", "uuid", key: 1), column("day", "date", key: 2), column("steps", "integer"),
        ]),
        table("group_images", 41, [column("group_id", "uuid", key: 1), column("original_path", "text")]),
        table("webhook_events_log", 9_812, [column("received_at", "timestamptz"), column("payload", "jsonb")]),
        table("fight_standings", nil, [column("username", "text"), column("steps", "bigint")], kind: .view),
        table("weekly_leaderboard", 3_120, [column("week", "date"), column("steps", "bigint")], kind: .materializedView),
    ]

    private static func labels(_ name: String, _ values: [String]) -> BNDataEnum {
        BNDataEnum.with {
            $0.name = name
            $0.labels = values
        }
    }

    static let schema = BNDataSchema.with {
        $0.server = "PostgreSQL 17.4"
        $0.namespaces = [BNDataNamespace.with {
            $0.name = "public"
            $0.objects = objects
            $0.enums = [
                labels("fight_status", ["draft", "active", "finished", "cancelled"]),
                labels("fight_metric", ["steps", "distance", "active_minutes"]),
                labels("member_role", ["owner", "admin", "member"]),
            ]
        }]
    }
    private static let sqliteSchema = BNDataSchema.with {
        $0.server = "SQLite 3.46.1"
        $0.namespaces = [BNDataNamespace.with {
            $0.name = "main"
            $0.objects = [table("activities", nil, [column("id", "INTEGER", key: 1), column("name", "TEXT")])]
        }]
    }

    private static func foreignKey(_ from: String, _ column: String, to: String) -> BNDataForeignKey {
        BNDataForeignKey.with {
            $0.name = "\(from)_\(column)_fkey"
            $0.fromNamespace = "public"
            $0.fromName = from
            $0.fromColumns = [column]
            $0.toNamespace = "public"
            $0.toName = to
            $0.toColumns = ["id"]
            $0.onUpdate = "NO ACTION"
            $0.onDelete = to == "profiles" ? "RESTRICT" : "CASCADE"
        }
    }

    private static func index(_ name: String, _ columns: String, primary: Bool = false) -> BNDataIndex {
        BNDataIndex.with {
            $0.name = name
            $0.primary = primary
            $0.unique = primary
            $0.definition = "CREATE \(primary ? "UNIQUE " : "")INDEX \(name) ON public.fights USING btree (\(columns))"
        }
    }

    private static func text(_ name: String, _ definition: String) -> BNDataNamedText {
        BNDataNamedText.with {
            $0.name = name
            $0.definition = definition
        }
    }

    private static func policy(_ name: String, _ command: String, _ condition: String) -> BNDataPolicy {
        BNDataPolicy.with {
            $0.name = name
            $0.command = command
            $0.roles = ["authenticated"]
            $0.permissive = true
            if command == "INSERT" { $0.withCheck = condition } else { $0.using = condition }
        }
    }

    static let fightStructure = BNDataStructure.with {
        $0.object = fights
        $0.primaryKeyName = "fights_pkey"
        $0.keysOut = [foreignKey("fights", "created_by", to: "profiles")]
        $0.keysIn = [foreignKey("fight_members", "fight_id", to: "fights"), foreignKey("group_images", "group_id", to: "fights")]
        $0.indexes = [
            index("fights_pkey", "id", primary: true), index("fights_status_ends_at_idx", "status, ends_at"),
            index("fights_created_by_idx", "created_by"),
        ]
        $0.checks = [text("fights_goal_positive", "CHECK (goal IS NULL OR goal > 0)"), text("fights_dates_in_order", "CHECK (ends_at > starts_at)")]
        $0.triggers = [text("fights_sync", "CREATE TRIGGER fights_sync AFTER UPDATE ON fights FOR EACH ROW EXECUTE FUNCTION sync_daily_total()")]
        $0.rowSecurity = true
        $0.policies = [
            policy("Members read their fights", "SELECT", "(is_fight_member(id) OR (created_by = auth.uid()))"),
            policy("The creator edits a fight", "UPDATE", "(created_by = auth.uid())"),
            policy("Anyone signed in starts a fight", "INSERT", "(created_by = auth.uid())"),
        ]
        $0.hasSize_p = true
        $0.tableBytes = 57_344
        $0.indexBytes = 49_152
        $0.totalBytes = $0.tableBytes + $0.indexBytes
    }

    private static func structure(of object: BNDataObject) -> BNDataStructure {
        if object.name == fights.name { return fightStructure }
        var details = BNDataStructure()
        details.object = object
        switch object.name {
        case "activities": details.definition = "CREATE TABLE activities (id INTEGER PRIMARY KEY, name TEXT NOT NULL)"
        case "fight_standings": details.definition = "SELECT username, steps FROM profiles JOIN daily_totals ON id = user_id"
        case "weekly_leaderboard": details.definition = "SELECT date_trunc('week', day) AS week, sum(steps) AS steps FROM daily_totals GROUP BY 1"
        default:
            if object.columns.contains(where: { $0.keyPosition > 0 }) { details.primaryKeyName = object.name + "_pkey" }
            details.keysIn = fightStructure.keysOut.filter { $0.toName == object.name }
            details.keysOut = fightStructure.keysIn.filter { $0.fromName == object.name }
        }
        return details
    }

    // MARK: Rows

    private static let names = [
        "Marc Lamy", "Tom Kim", "Jules Benali", "Wen David", "Alice Okafor", "Lukas Vincent",
        "Amara Laurent", "Bérénice Okafor", "Capucine Moreau", "Élise Ferreira", "Léa Bernard", "Louis Moreau",
        "Alice Müller", "Samir Durand", "Alice Morel", "Priya Faure", "Camille Ferreira", "Jules Patel",
        "Louis Benali", "Inès Vincent", "Samir André", "Sofia Moreau", "Hugo Garcia", "Mathis David",
        "Priya Bernard", "Wen Patel", "Malo Bertrand", "Léa André", "Léa Bertrand", "Lucas Garcia",
    ]
    private static let cities = ["Paris", "London", "Lyon", "Toronto", "Paris", "Berlin"]
    private static let zones = ["Europe/Paris", "Europe/London", "Europe/Paris", "America/Toronto", "Europe/Paris", "Europe/Berlin"]
    private static let bios = [
        "Training for my first marathon. ", "Running since 2019, mostly along the river.",
        "Here for the trash talk.", "Dad of two, I walk the school run.", "Physiotherapist. I will race you.",
        "I bike to work every day.", "Former swimmer turned runner.", "Night shift nurse, early morning runs.",
    ]
    private static let preferences = #"{"units":"metric","notifications":{"dailySummary":true,"fightEnds":true},"weekStartsOn":"monday"}"#

    private static func profileID(_ i: Int) -> String {
        String(format: "2c835484-f3e3-4224-ac1e-%012x", i)
    }

    private static func fightID(_ i: Int) -> String {
        String(format: "4c1e9b2a-7d10-4f3b-9a55-%012x", i)
    }

    private static let profileRows: [[String?]] = (0..<Int(profiles.rowEstimate)).map { i in
        let name = names[i % names.count]
        let base = name.folding(options: [.diacriticInsensitive], locale: nil).lowercased().replacingOccurrences(of: " ", with: "")
        let username = i == 0 ? "marc" : base + (i < names.count ? "" : String(i))
        var bio: String? = i.isMultiple(of: 3) ? nil : bios[(i + bios.count - 1) % bios.count]
        if i == 1 { bio = String(repeating: bios[0], count: Limits.dataCellMaxBytes / bios[0].utf8.count + 2) }
        return [
            profileID(i), username, i % 11 == 5 ? nil : name, i % 3 == 1 ? nil : "avatars/\(profileID(i)).png",
            bio, cities[i % cities.count], zones[i % zones.count], i.isMultiple(of: 6) ? "Paris Running Club" : nil,
            i % 4 == 1 ? "false" : "true", preferences, "2026-04-12 06:28:00+02", "2026-05-06 06:28:00+02",
        ]
    }

    private static let active = [
        ("Morning battles", 36), ("The 50+ challenge", 32), ("Couch to 5k, together", 10), ("Spring is coming", 10),
        ("Night shift steps", 8), ("Ski season prep", 8), ("Advent steps", 4),
    ]

    private static func records(for name: String) -> [[String?]] {
        switch name {
        case "profiles": return profileRows
        case "fights":
            return (0..<Int(fights.rowEstimate)).map { i in
                let title = active[i % active.count].0
                return [
                    fightID(i), title, i < active.count ? "active" : "finished", "steps", "10000", "Run", "Europe/Paris",
                    "2026-11-01 00:00:00+01", "2026-12-01 00:00:00+01", nil, #"{"visibility":"members"}"#,
                    profileID(i), "2026-10-28 14:45:00+01",
                ]
            }
        case "fight_members": return [[fightID(0), profileID(0), "owner"], [fightID(0), profileID(1), "member"]]
        case "strava_athletes": return [["4821", profileID(0)]]
        case "strava_activities": return [["48210", "Morning run", "7620"]]
        case "daily_totals": return [[profileID(0), "2026-11-13", "12740"]]
        case "group_images": return [[fightID(0), "covers/morning.png"]]
        case "webhook_events_log": return [["2026-11-13 06:45:00+01", #"{"object_type":"activity"}"#]]
        case "fight_standings": return [["marc", "12740"], ["tomkim", "9050"]]
        case "weekly_leaderboard": return [["2026-11-09", "66400"]]
        case "activities": return [["1", "Morning run"], ["2", "Evening walk"]]
        default: return []
        }
    }

    private static func row(_ fields: [String?], full: Bool = false) -> BNDataRow {
        var row = BNDataRow()
        row.cells = fields.map { value in
            var cell = BNDataCell()
            let raw = value ?? ""
            cell.isNull = value == nil
            cell.bytes = UInt64(raw.utf8.count)
            // The one long value in the sample is ASCII.
            cell.cut = !full && raw.utf8.count > Limits.dataCellMaxBytes
            cell.text = cell.cut ? String(raw.prefix(Limits.dataCellMaxBytes)) : raw
            return cell
        }
        return row
    }

    private static func resultColumn(_ field: BNDataColumn) -> BNDataResultColumn {
        BNDataResultColumn.with {
            $0.name = field.name
            $0.type = field.type
        }
    }

    private static func matches(_ text: String?, _ filter: BNDataFilter) -> Bool {
        if filter.op == .isNull { return text == nil }
        if filter.op == .notNull { return text != nil }
        guard let text else { return false }
        switch filter.op {
        case .contains: return text.localizedCaseInsensitiveContains(filter.value)
        case .startsWith: return text.hasPrefix(filter.value)
        case .equal: return text == filter.value
        case .notEqual: return text != filter.value
        case .less: return text.localizedStandardCompare(filter.value) == .orderedAscending
        case .greater: return text.localizedStandardCompare(filter.value) == .orderedDescending
        default: return false
        }
    }

    private static func page(_ object: BNDataObject, _ request: BNReadDataRows) -> BNDataResult {
        let fields = object.columns.map(\.name)
        var rows = records(for: object.name)
        for filter in request.filters {
            if let index = fields.firstIndex(of: filter.column) { rows = rows.filter { matches($0[index], filter) } }
        }
        if let index = fields.firstIndex(of: request.sortColumn) {
            rows.sort {
                let order = ($0[index] ?? "").localizedStandardCompare($1[index] ?? "")
                return order == (request.descending ? .orderedDescending : .orderedAscending)
            }
        }
        let remaining = rows.dropFirst(Int(clamping: request.offset))
        var page = BNDataResult()
        page.columns = object.columns.map { resultColumn($0) }
        page.rows = remaining.prefix(Limits.dataPageRows).map { row($0) }
        page.more = remaining.count > page.rows.count
        page.elapsedMs = 6
        return page
    }

    private static func fullCell(_ object: BNDataObject, _ request: BNReadDataCell) throws -> BNDataResult {
        let keys = object.columns.indices.filter { object.columns[$0].keyPosition > 0 }
        guard !keys.isEmpty else { throw CommandError(code: .failedPrecondition, message: "This table has no primary key.") }
        guard let index = object.columns.firstIndex(where: { $0.name == request.column }) else {
            throw CommandError(code: .invalidArgument, message: "No column \(request.column).")
        }
        var result = BNDataResult()
        result.columns = [resultColumn(object.columns[index])]
        if let values = records(for: object.name).first(where: { fields in keys.compactMap { fields[$0] } == request.key }) {
            result.rows = [row([values[index]], full: true)]
        }
        return result
    }

    // MARK: Console

    static let query = """
        SELECT f.name, count(*) AS members
        FROM fights f
        JOIN fight_members fm ON fm.fight_id = f.id
        WHERE f.status = 'active'
        GROUP BY f.name
        ORDER BY members DESC;
        """
    static let invalidQuery = "SELECT * FROM fight_member;"
    static let result = BNDataResult.with {
        $0.columns = [resultColumn(column("name", "text")), resultColumn(column("members", "bigint"))]
        $0.rows = active.map { row([$0.0, String($0.1)]) }
        $0.elapsedMs = 14
        $0.tag = "SELECT \($0.rows.count)"
    }
    static let failure = BNDataResult.with {
        $0.error.code = "42P01"
        $0.error.message = "relation \"fight_member\" does not exist"
        $0.error.detail = "No matching table was found in the current schema."
        $0.error.hint = "Did you mean \"fight_members\"?"
        $0.error.position = UInt32("SELECT * FROM ".count + 1)
        $0.elapsedMs = 2
    }

    private static func run(_ request: BNRunDataQuery) -> BNDataResult {
        let statement = request.sql.trimmingCharacters(in: .whitespacesAndNewlines)
        if statement == query { return result }
        if statement == invalidQuery { return failure }
        let catalog = request.connectionID == sqlite.connectionID ? sqliteSchema : schema
        for space in catalog.namespaces {
            for object in space.objects where statement == Connection.dataCountSQL(namespace: space.name, name: object.name) {
                var count = BNDataResult()
                count.columns = [resultColumn(column("count", "bigint"))]
                count.rows = [row([String(records(for: object.name).count)])]
                count.tag = "SELECT 1"
                count.elapsedMs = 3
                return count
            }
        }
        var unavailable = BNDataResult()
        unavailable.error.message = "Only the sample queries run in this fixture."
        return unavailable
    }

    // MARK: Fixture

    static func answer(_ body: BNCommand.OneOf_Body) throws -> BNCommandResult.OneOf_Result {
        func object(_ id: String, _ namespace: String, _ name: String) throws -> BNDataObject {
            let catalog = id == sqlite.connectionID ? sqliteSchema : schema
            guard let space = catalog.namespaces.first(where: { $0.name == namespace }),
                  let found = space.objects.first(where: { $0.name == name }) else {
                throw CommandError(code: .notFound, message: "No table \(namespace).\(name). Refresh the schema.")
            }
            return found
        }

        switch body {
        case .listDataConnections: return .dataConnections(.with { $0.connections = connections })
        case .readDataSchema(let read): return .dataSchema(read.connectionID == sqlite.connectionID ? sqliteSchema : schema)
        case .readDataStructure(let read):
            return .dataStructure(structure(of: try object(read.connectionID, read.namespace, read.name)))
        case .readDataRows(let read):
            return .dataResult(page(try object(read.connectionID, read.namespace, read.name), read))
        case .readDataCell(let read):
            return .dataResult(try fullCell(object(read.connectionID, read.namespace, read.name), read))
        case .runDataQuery(let request): return .dataResult(run(request))
        case .stopDataRun: return .done(BNDone())
        default: throw CommandError(code: .invalidArgument, message: "Not a Data command.")
        }
    }

    static func show(_ state: String, on model: DataModel) {
        model.home()
        model.error = nil
        model.failures = [:]
        model.connections = connections
        model.selectedID = state == "production" ? production.connectionID : local.connectionID
        model.schemas = [model.selectedID: schema]
        if state == "home-failed" {
            model.selectedID = preview.connectionID
            model.failures[preview.connectionID] = "Could not connect to \(preview.address): connection timed out."
            return
        }
        guard state != "home" else { return }
        model.browsing = true
        model.namespace = "public"
        switch state {
        case "structure":
            model.object = fights
            model.page = .structure
            model.structure = fightStructure
        case "console", "console-error":
            model.page = .console
            model.sql = state == "console" ? query : invalidQuery
            model.consoleStatement = DataStatement(model.sql, selection: NSRange(location: 0, length: 0))
            model.console = state == "console" ? result : failure
            let other = state == "console" ? invalidQuery : query
            for statement in [other, model.sql] {
                model.history.record(statement, host: model.hostID, connection: model.selectedID)
            }
        default:
            model.object = profiles
            var request = BNReadDataRows()
            if state == "filter" {
                request.filters = [.with {
                    $0.column = "city"
                    $0.op = .equal
                    $0.value = "Paris"
                }]
                model.filters = request.filters
                model.filterOpen = true
            }
            model.rows = page(profiles, request)
            if state == "cell" { model.selectCell(row: 1, column: 4) }
            else { model.selectCell(row: 0, column: 2) }
        }
    }
}
