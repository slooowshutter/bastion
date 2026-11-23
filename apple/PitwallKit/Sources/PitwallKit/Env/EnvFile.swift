import Foundation

// Card A1301. An env file, read the way dotenv reads it, then put in order: each variable with the service it
// belongs to, its value masked until the owner asks, the keys its template has and it lacks
// (CONTRACTS-13.md 5.1). The web's testing-ui/app/shared/env-file.ts rule for rule, with the regex of
// env-detect.ts that says which data store a line points to (`EnvDetect` below). The Mac app's view is
// `PitwallMacUI/Env/`.
//
// The patterns are the web's, written for ICU: `\w` and `\d` became `[A-Za-z0-9_]` and `[0-9]`, and `\b`
// after a host `(?![A-Za-z0-9_])`, because ICU reads those three with every alphabet and JavaScript with
// ASCII only. Lengths are counted in UTF-16 units, as JavaScript's `length` counts them.

/// One variable of an env file, or of its template (a `missing` row).
public struct EnvVar: Equatable, Sendable {
    /// The line of the key, from 1.
    public var line: Int
    /// Its last line: a quoted value may run over several.
    public var end: Int
    public var key: String
    /// Without its quotes. A double-quoted value may hold line breaks.
    public var value: String
    /// The comment that goes with it: the lines just above it inside its block, and the end of its own line.
    public var note: String
    /// `# KEY=value`: written down, but the app does not read it.
    public var commented: Bool
    /// The `#` heading of its block, "" above the first one.
    public var section: String
    /// A later line sets the same key, and the later line wins.
    public var replacedAt: Int?
    /// In the template, not in this file. Its line is the template's.
    public var missing = false
    /// The data store the address points to, when it is not the group's own name (a Postgres address under
    /// Supabase).
    public var engine: String?

    public init(
        line: Int, end: Int, key: String, value: String, note: String = "", commented: Bool = false, section: String = "",
        replacedAt: Int? = nil, missing: Bool = false, engine: String? = nil
    ) {
        self.line = line
        self.end = end
        self.key = key
        self.value = value
        self.note = note
        self.commented = commented
        self.section = section
        self.replacedAt = replacedAt
        self.missing = missing
        self.engine = engine
    }
}

/// A row of the view: a variable of the file, or a `missing` one of its template (the web's `EnvRow`).
public typealias EnvRow = EnvVar

/// A `#` heading of the file, with the comment lines right under it.
public struct EnvSection: Equatable, Sendable {
    public var title: String
    public var detail: String

    public init(title: String, detail: String) {
        self.title = title
        self.detail = detail
    }
}

/// The color of a family's dot: one of the web's, or the theme's `soft` or `faint`.
public enum EnvColor: Equatable, Sendable {
    case hex(UInt32)
    case soft
    case faint
}

/// The kind of service a group is: "Databases", "Payments", or "" for the app's own settings and the strays.
public struct EnvFamily: Equatable, Sendable {
    public var name: String
    public var color: EnvColor

    public init(name: String, color: EnvColor) {
        self.name = name
        self.color = color
    }
}

/// The rows of one service, or of one heading.
public struct EnvGroup: Equatable, Sendable {
    public var id: String
    public var name: String
    public var family: EnvFamily
    public var rows: [EnvRow]

    public init(id: String, name: String, family: EnvFamily, rows: [EnvRow]) {
        self.id = id
        self.name = name
        self.family = family
        self.rows = rows
    }
}

/// How a value reads before it is revealed (`EnvFile.shown`).
public struct EnvShown: Equatable, Sendable {
    /// What the row shows: the masked value, or the value.
    public var text: String
    /// Something is masked: the row offers Show.
    public var hidden: Bool
    /// The lines of the value.
    public var lines: Int

    public init(text: String, hidden: Bool, lines: Int) {
        self.text = text
        self.hidden = hidden
        self.lines = lines
    }
}

/// The web's `env-file.ts`.
public enum EnvFile {
    /// `.env`, `.env.local`, `web/.env.production`, `.env.example`, `prod.env`.
    public static func isEnvFile(_ path: String) -> Bool {
        envFilePattern.test(path)
    }

    /// A template checked in with placeholders, as `.env.example`: its values are not secrets.
    public static func isEnvTemplate(_ path: String) -> Bool {
        templatePattern.test(path)
    }

    // MARK: Reading

    /// The variables of an env file, in file order, and its `#` headings.
    public static func parseEnv(_ text: String) -> (vars: [EnvVar], sections: [EnvSection]) {
        let lines = splitLines(normalizeBreaks(text))
        var vars: [EnvVar] = []
        var sections: [EnvSection] = []
        var section = ""
        var doc: [String] = []
        // A comment after a blank line (or at the top) heads a block; the comments right under it describe the block.
        var atBlockStart = true
        var inHeading = false
        var index = 0
        while index < lines.count {
            let line = lines[index]
            let off = offPattern.groups(line)
            let on = off == nil ? assignPattern.groups(line) : nil
            if let found = on ?? off {
                let read = readValue(jsTrim(found[2]), lines[(index + 1)...])
                let note = (doc + [read.note]).filter { !$0.isEmpty }.joined(separator: " ")
                vars.append(
                    EnvVar(line: index + 1, end: index + 1 + read.used, key: found[1], value: read.value, note: note, commented: off != nil, section: section))
                index += read.used
                doc = []
                atBlockStart = false
                inHeading = false
            } else if commentPattern.test(line) {
                let said = words(line)
                if !said.isEmpty {
                    if atBlockStart {
                        section = said
                        sections.append(EnvSection(title: said, detail: ""))
                        atBlockStart = false
                        inHeading = true
                    } else if inHeading, let last = sections.indices.last {
                        sections[last].detail = [sections[last].detail, said].filter { !$0.isEmpty }.joined(separator: " ")
                    } else {
                        doc.append(said)
                    }
                }
            } else if jsTrim(line).isEmpty {
                atBlockStart = true
                inHeading = false
                doc = []
            }
            index += 1
        }
        // dotenv keeps the last line that sets a key.
        var last: [String: Int] = [:]
        for item in vars.indices where !vars[item].commented {
            if let before = last[vars[item].key] { vars[before].replacedAt = vars[item].line }
            last[vars[item].key] = item
        }
        return (vars, sections)
    }

    /// One value as dotenv reads it, from the text after `=`: quotes, an end-of-line comment, a quoted value over
    /// several lines. `used`: the lines after the first one that the value took.
    static func readValue(_ first: String, _ rest: ArraySlice<String>) -> (value: String, note: String, used: Int) {
        if let quote = first.unicodeScalars.first, quote == "\"" || quote == "'" || quote == "`" {
            var text = String(first.unicodeScalars.dropFirst())
            var used = 0
            var close = closing(text, quote)
            // Only double quotes and backticks run over several lines, as in dotenv.
            while close == nil, quote != "'", used < rest.count {
                text += "\n" + rest[rest.startIndex + used]
                used += 1
                close = closing(text, quote)
            }
            guard let close else { return (first, "", 0) }
            let scalars = text.unicodeScalars
            let inner = String(scalars[..<close])
            let value = quote == "\"" ? replaceLiteral(replaceLiteral(inner, #"\n"#, "\n"), #"\""#, "\"") : inner
            return (value, comment(String(scalars[scalars.index(after: close)...])), used)
        }
        guard let at = noteStartPattern.firstRange(in: first) else { return (jsTrim(first), "", 0) }
        return (jsTrim(String(first.utf16Prefix(at.location))), comment(String(first.utf16Suffix(from: at.location))), 0)
    }

    /// The place of the quote that closes a value, a backslash escaping the character after it.
    private static func closing(_ text: String, _ quote: Unicode.Scalar) -> String.Index? {
        let scalars = text.unicodeScalars
        var index = scalars.startIndex
        while index < scalars.endIndex {
            if scalars[index] == "\\" {
                index = scalars.index(after: index)
                guard index < scalars.endIndex else { return nil }
            } else if scalars[index] == quote {
                return index
            }
            index = scalars.index(after: index)
        }
        return nil
    }

    private static func comment(_ tail: String) -> String {
        jsTrim(commentStartPattern.replacingFirst(in: tail, with: ""))
    }

    /// The comment's words, without the `#` and the rules around it (`# ==== Supabase ====`).
    private static func words(_ line: String) -> String {
        rulePattern.replacingAll(in: hashesPattern.replacingFirst(in: line, with: ""), with: "")
    }

    // MARK: Services

    /// The rows by service, in the order the file first names each one. A key that no rule knows joins the others
    /// that share its first word (COCKPIT_URL and COCKPIT_TOKEN make "Cockpit"); a key alone goes to "Other", last.
    public static func groupByService(_ rows: [EnvRow]) -> [EnvGroup] {
        let found = rows.map { (row: $0, service: serviceOf($0)) }
        func firstWord(_ key: String) -> String {
            let bare = publicPattern.replacingFirst(in: key, with: "")
            return bare.unicodeScalars.split(separator: "_", omittingEmptySubsequences: false).first.map { String($0) } ?? ""
        }
        var words: [String: Int] = [:]
        for item in found where item.service.id.isEmpty { words[firstWord(item.row.key), default: 0] += 1 }
        var order: [String] = []
        var groups: [String: EnvGroup] = [:]
        for item in found {
            var (id, name, family) = (item.service.id, item.service.name, item.service.family)
            if id.isEmpty {
                let word = firstWord(item.row.key)
                (id, name, family) = (words[word] ?? 0) > 1 && word.utf16.count > 1 ? ("word:\(word)", titleCase(word), "other") : ("other", "Other", "other")
            }
            var row = item.row
            if let engine = item.service.engine { row.engine = engine }
            if groups[id] == nil {
                order.append(id)
                groups[id] = EnvGroup(id: id, name: name, family: families[family] ?? otherFamily, rows: [])
            }
            groups[id]?.rows.append(row)
        }
        // The app's own settings first, then each service where the file first names it, the strays last.
        func rank(_ group: EnvGroup) -> Double {
            if group.id == "app" { return -1 }
            if group.id == "other" { return .infinity }
            return group.rows.map { $0.missing ? 1e6 + Double($0.line) : Double($0.line) }.min() ?? .infinity
        }
        let made = order.compactMap { groups[$0] }
        // JavaScript's sort is stable: groups of the same rank keep the order they were made in.
        return made.indices.sorted { (rank(made[$0]), $0) < (rank(made[$1]), $1) }.map { made[$0] }
    }

    /// The rows by the file's own `#` headings, as written.
    public static func groupBySection(_ rows: [EnvRow], _ sections: [EnvSection]) -> [EnvGroup] {
        var detail: [String: String] = [:]
        for section in sections { detail[section.title] = section.detail }
        var order: [String] = []
        var groups: [String: EnvGroup] = [:]
        for row in rows {
            let id = row.missing ? "missing" : row.section
            if groups[id] == nil {
                order.append(id)
                let name = row.missing ? "Missing here" : row.section.isEmpty ? "Top of the file" : row.section
                let family = EnvFamily(name: row.missing ? "" : detail[row.section] ?? "", color: otherFamily.color)
                groups[id] = EnvGroup(id: id, name: name, family: family, rows: [])
            }
            groups[id]?.rows.append(row)
        }
        return order.compactMap { groups[$0] }
    }

    /// The keys a template sets that this file does not, so the app may miss them. Lines of the template stay off.
    public static func missingFrom(_ vars: [EnvVar], template: [EnvVar]) -> [EnvRow] {
        let here = Set(vars.map(\.key))
        return template.filter { !$0.commented && !here.contains($0.key) }.map { item in
            var row = item
            row.missing = true
            return row
        }
    }

    /// The template next to an env file: `.env.example` beside `.env.local`.
    public static func templateOf(_ path: String, paths: [String]) -> String? {
        let known = Set(paths)
        return templateCandidates(path).first { known.contains($0) }
    }

    /// The paths `templateOf` looks for, in its order: the first that exists is the template. None for a template.
    public static func templateCandidates(_ path: String) -> [String] {
        guard !isEnvTemplate(path) else { return [] }
        let slash = path.unicodeScalars.lastIndex(of: "/")
        let folder = slash.map { String(path.unicodeScalars[...$0]) } ?? ""
        let base = slash.map { String(path.unicodeScalars[path.unicodeScalars.index(after: $0)...]) } ?? path
        let names = ["\(base).example", ".env.example", ".env.sample", ".env.template", ".env.local.example", ".env.dist"]
        return names.map { folder + $0 }
    }

    /// Keys the browser bundle gets: anyone who opens the site can read them.
    public static func isPublic(_ key: String) -> Bool {
        publicPattern.test(key)
    }

    // MARK: Writing

    /// A key as it may be written: upper case, words joined by "_" (what people type: "stripe secret-key").
    public static func keyFrom(_ typed: String) -> String {
        let joined = keySpacePattern.replacingAll(in: typed.uppercased(), with: "_")
        return keyDigitsPattern.replacingFirst(in: keyOtherPattern.replacingAll(in: joined, with: ""), with: "")
    }

    /// `KEY=value`, quoted when dotenv would read the bare value otherwise (a space, a #, a quote).
    public static func envLine(key: String, value: String) -> String {
        guard quoteNeedPattern.test(value) else { return "\(key)=\(value)" }
        return "\(key)=\"\(replaceLiteral(value, "\"", "\\\""))\""
    }

    /// The file with a new variable: under `after` (a line of the file), or at its end, under a new `# heading`
    /// when one is given. Returns the line the key landed on. Every other line stays as it was written.
    public static func addVariable(_ text: String, line: String, after: Int? = nil, heading: String? = nil) -> (text: String, line: Int) {
        var lines = splitLines(text)
        let ends = text.unicodeScalars.last == "\n"
        if ends { lines.removeLast() }
        if let after {
            lines.insert(line, at: min(max(after, 0), lines.count))
            return (lines.joined(separator: "\n") + (ends ? "\n" : ""), after + 1)
        }
        while let last = lines.last, jsTrim(last).isEmpty { lines.removeLast() }
        if let heading, !heading.isEmpty {
            if !lines.isEmpty { lines.append("") }
            lines.append("# \(heading)")
        }
        lines.append(line)
        return (lines.joined(separator: "\n") + "\n", lines.count)
    }

    /// The last line of a group's own variables in the file, to write a new one under it. None for a group of
    /// missing keys.
    public static func lastLineOf(_ rows: [EnvRow]) -> Int? {
        rows.filter { !$0.missing }.map(\.end).max()
    }

    /// The start the keys of a group share, to begin a new key with: "STRIPE_" in Stripe, "SUPABASE_" in Supabase,
    /// "" in App.
    public static func prefixOf(_ rows: [EnvRow]) -> String {
        guard let first = rows.first else { return "" }
        // NEXT_PUBLIC_ is set aside, so NEXT_PUBLIC_STRIPE_PUBLISHABLE_KEY still says STRIPE_. It comes back when
        // every key has it.
        let publics = rows.map { publicPattern.firstMatch(in: $0.key) ?? "" }
        let shared = publics.allSatisfy { $0 == publics[0] } ? publics[0] : ""
        var common = Array(publicPattern.replacingFirst(in: first.key, with: "").utf16)
        for row in rows.dropFirst() {
            let other = Array(publicPattern.replacingFirst(in: row.key, with: "").utf16)
            var index = 0
            while index < common.count, index < other.count, common[index] == other[index] { index += 1 }
            common = Array(common[..<index])
        }
        // Whole words only: STRIPE_, not STRIPE_S.
        let words = common.lastIndex(of: UInt16(UInt8(ascii: "_"))).map { String(decoding: common[...$0], as: UTF16.self) } ?? ""
        return words.isEmpty ? "" : shared + words
    }

    /// Where a new key goes in the services view: its group, the line to write it under, and whether the group is
    /// new.
    public static func placeFor(_ vars: [EnvVar], key: String, value: String = "") -> (group: EnvGroup, after: Int?, isNew: Bool) {
        let known = Set(groupByService(vars).map(\.id))
        let probe = EnvVar(line: Int.max, end: Int.max, key: key, value: value)
        let groups = groupByService(vars + [probe])
        // The probe is in exactly one group.
        let group = groups.first { $0.rows.contains { $0.line == probe.line } } ?? EnvGroup(id: "other", name: "Other", family: otherFamily, rows: [probe])
        return (group, lastLineOf(group.rows.filter { $0.line != probe.line }), !known.contains(group.id))
    }

    // MARK: Values

    /// How a value reads before it is revealed: an address keeps its shape with the password hidden, a key shows
    /// only its kind. A template's values are placeholders, never masked. Three rules are stricter than the web's,
    /// where the web's leak (CONTRACTS-13.md 5.1 (a) to (c)): an address's password runs to its last `@`
    /// (`userinfo`), a secret key's number is masked, and a value of several lines is masked whole.
    public static func shown(_ row: EnvVar, template: Bool) -> EnvShown {
        let value = row.value
        let parts = splitLines(value)
        let lines = parts.count
        if template || value.isEmpty || value.hasPrefix("${") { return EnvShown(text: parts.first ?? "", hidden: false, lines: lines) }
        if let pem = pemPattern.groups(value) { return EnvShown(text: "\(pem[1].lowercased()) ••••", hidden: true, lines: lines) }
        // CONTRACTS-13.md 5.1 (c): the rules below read one line. A value of several lines is a key, a certificate
        // or JSON, and is masked whole ("•••• N lines"); a trailing line break counts.
        if lines > 1 { return EnvShown(text: "••••", hidden: true, lines: lines) }
        let secret = secretKeyPattern.test(row.key)
        if let url = urlPattern.groups(value) {
            let (auth, rest) = userinfo(url[2])
            // user:password@ hides everything after the first ":"; a bare user@ in a secret key (a Sentry DSN) is the
            // secret itself.
            let user: String =
                if let colon = auth.firstIndex(of: ":") { auth[..<colon] + ":••••@" } else if !auth.isEmpty && secret { "••••@" } else { String(auth) }
            let text = url[1] + user + secretParamPattern.replacingAll(in: String(rest), with: "$1••••")
            return EnvShown(text: text, hidden: text != value, lines: lines)
        }
        // A flag or a path is never a secret; a number is one under a secret key (REDIS_PASSWORD=123456).
        if pathPattern.test(value) || flagPattern.test(value) || (!secret && numberPattern.test(value)) {
            return EnvShown(text: value, hidden: false, lines: lines)
        }
        let length = value.utf16.count
        let tokenish =
            length >= 20 && digitPattern.test(value) && letterPattern.test(value) && !spacePattern.test(value) && !domainPattern.test(value)
        if !secret && !tokenish { return EnvShown(text: value, hidden: false, lines: lines) }
        // The kind of a key stays readable when it says it: sk_test_, sb_secret_, vercel_blob_rw_.
        let prefix = kindPrefixPattern.firstMatch(in: value) ?? ""
        return EnvShown(text: "\(Double(prefix.utf16.count) <= Double(length) / 2 ? prefix : "")••••", hidden: true, lines: lines)
    }

    /// The user and password part of what follows `scheme://`, with its `@`, and the rest of the address.
    /// CONTRACTS-13.md 5.1 (a): when the text before the first `@` holds a `:`, it is a password, which may hold `/`,
    /// `@`, `?` or `#`: the part runs to the last `@` of the whole value. Else (a bare `user@`, or none) it runs to the
    /// last `@` before the first `?` or `#`. Taking too much only masks more.
    static func userinfo(_ tail: String) -> (auth: Substring, rest: Substring) {
        guard let first = tail.firstIndex(of: "@") else { return ("", tail[...]) }
        let cut = tail.firstIndex { $0 == "?" || $0 == "#" } ?? tail.endIndex
        let at = tail[..<first].contains(":") ? tail.lastIndex(of: "@") : tail[..<cut].lastIndex(of: "@")
        guard let at else { return ("", tail[...]) }
        let after = tail.index(after: at)
        return (tail[..<after], tail[after...])
    }

    /// A live payment key in a file on a laptop: worth a look.
    public static func isLiveKey(_ value: String) -> Bool {
        liveKeyPattern.test(value)
    }

    // MARK: The service of a variable

    private static let otherFamily = EnvFamily(name: "", color: .faint)

    /// The finder's families and colors (fitfight, env-detect playground), and the ones an app's env file needs
    /// beyond data.
    private static let families: [String: EnvFamily] = [
        "app": EnvFamily(name: "", color: .soft),
        "databases": EnvFamily(name: "Databases", color: .hex(0x7EB2FF)),
        "backends": EnvFamily(name: "Backends", color: .hex(0xFFAE6B)),
        "caches": EnvFamily(name: "Caches", color: .hex(0xFF8A7F)),
        "documents": EnvFamily(name: "Documents and graphs", color: .hex(0xB993FF)),
        "search": EnvFamily(name: "Search", color: .hex(0xF2C75C)),
        "vectors": EnvFamily(name: "Vectors", color: .hex(0x5FD6C6)),
        "warehouses": EnvFamily(name: "Warehouses", color: .hex(0xA5D46F)),
        "files": EnvFamily(name: "Files", color: .hex(0xEC9AD8)),
        "queues": EnvFamily(name: "Queues and jobs", color: .hex(0x9FB0CC)),
        "cloud": EnvFamily(name: "Cloud", color: .hex(0xCFCFD6)),
        "ai": EnvFamily(name: "AI", color: .hex(0xC4A7FF)),
        "payments": EnvFamily(name: "Payments", color: .hex(0x7FD1A8)),
        "auth": EnvFamily(name: "Sign-in", color: .hex(0xF2D07A)),
        "email": EnvFamily(name: "Email", color: .hex(0x8FD0FF)),
        "messaging": EnvFamily(name: "Messages", color: .hex(0x9FB0CC)),
        "analytics": EnvFamily(name: "Analytics", color: .hex(0xA5D46F)),
        "monitoring": EnvFamily(name: "Errors and logs", color: .hex(0xFF9F7A)),
        "apis": EnvFamily(name: "APIs", color: .hex(0xCFCFD6)),
        "other": otherFamily,
    ]

    /// The kinds the regex returns (`EnvDetect`), with the finder's names.
    private static let kindName: [String: (name: String, family: String)] = {
        let kinds: [(String, String)] = [
            ("databases", "postgres Postgres|mysql MySQL|sqlserver SQL Server|oracle Oracle|sqlite SQLite|duckdb DuckDB|h2 H2|db2 Db2|hana SAP HANA|teradata Teradata|vertica Vertica|firebird Firebird|db Database"),
            ("backends", "supabase Supabase|convex Convex|hasura Hasura|appwrite Appwrite|pocketbase PocketBase|nhost Nhost|instantdb InstantDB|prisma_accelerate Prisma Accelerate"),
            ("caches", "redis Redis|memcached Memcached|cloudflare_kv Cloudflare KV"),
            ("documents", "mongodb MongoDB|cosmosdb Cosmos DB|couchbase Couchbase|couchdb CouchDB|arangodb ArangoDB|rethinkdb RethinkDB|dynamodb DynamoDB|firestore Firebase|cassandra Cassandra|neo4j Neo4j|surrealdb SurrealDB|edgedb EdgeDB|fauna Fauna|etcd etcd|consul Consul"),
            ("search", "elasticsearch Elasticsearch|opensearch OpenSearch|meilisearch Meilisearch|typesense Typesense|algolia Algolia|upstash_search Upstash Search|vespa Vespa"),
            ("vectors", "qdrant Qdrant|pinecone Pinecone|weaviate Weaviate|chroma Chroma|milvus Milvus|lancedb LanceDB|turbopuffer turbopuffer|upstash_vector Upstash Vector"),
            ("warehouses", "clickhouse ClickHouse|snowflake Snowflake|bigquery BigQuery|databricks Databricks|redshift Redshift|athena Athena|trino Trino|druid Druid|hive Hive|influxdb InfluxDB|questdb QuestDB"),
            ("files", "s3 S3 storage|gcs Google Cloud Storage|azure_storage Azure Storage|vercel_blob Vercel Blob|cloudinary Cloudinary|uploadthing UploadThing|bunny_storage Bunny Storage|files File server"),
            ("queues", "rabbitmq RabbitMQ|activemq ActiveMQ|kafka Kafka|nats NATS|mqtt MQTT|pulsar Pulsar|sqs SQS|servicebus Azure Service Bus|pubsub Pub/Sub|beanstalkd Beanstalkd"),
            ("cloud", "aws AWS|gcp Google Cloud"),
        ]
        var map: [String: (name: String, family: String)] = [:]
        for (family, list) in kinds {
            for pair in list.split(separator: "|") {
                guard let space = pair.firstIndex(of: " ") else { continue }
                map[String(pair[..<space])] = (String(pair[pair.index(after: space)...]), family)
            }
        }
        return map
    }()

    /// What the key or the address names, before the data regex: a service that is not a data store, or one whose
    /// name in the key says more than its address (SUPABASE_DIRECT_DB_URL is Supabase, even though it is a
    /// Postgres address). A key that no line names still lands in a group by its first word.
    private static let named: [(name: String, family: String, key: EnvPattern, host: EnvPattern?)] = {
        let list: [(String, String, String, String?)] = [
            ("Supabase", "backends", #"^SUPABASE_"#, #"\.supabase\.(?:co|com|in)(?![A-Za-z0-9_])"#),
            ("Cloudflare R2", "files", #"^R2_"#, #"\.r2\.cloudflarestorage\.com(?![A-Za-z0-9_])"#),
            ("Upstash QStash", "queues", #"^QSTASH_"#, #"qstash[A-Za-z0-9_.-]*\.upstash\.io(?![A-Za-z0-9_])"#),
            ("Inngest", "queues", #"^INNGEST_"#, nil),
            ("Trigger.dev", "queues", #"^TRIGGER_"#, nil),
            ("Stripe", "payments", #"^STRIPE_"#, nil),
            ("RevenueCat", "payments", #"^REVENUECAT_"#, nil),
            ("Lemon Squeezy", "payments", #"^LEMON(?:SQUEEZY)?_"#, nil),
            ("Paddle", "payments", #"^PADDLE_"#, nil),
            ("OpenAI", "ai", #"^OPENAI_"#, #"\.openai\.com(?![A-Za-z0-9_])"#),
            ("Anthropic", "ai", #"^ANTHROPIC_"#, #"\.anthropic\.com(?![A-Za-z0-9_])"#),
            ("Gemini", "ai", #"^(?:GEMINI|GOOGLE_GENERATIVE_AI|GOOGLE_AI)_"#, nil),
            ("OpenRouter", "ai", #"^OPENROUTER_"#, nil),
            ("Mistral", "ai", #"^MISTRAL_"#, nil),
            ("Groq", "ai", #"^GROQ_"#, nil),
            ("Replicate", "ai", #"^REPLICATE_"#, nil),
            ("fal", "ai", #"^FAL_"#, nil),
            ("ElevenLabs", "ai", #"^ELEVEN(?:LABS)?_"#, nil),
            ("Deepgram", "ai", #"^DEEPGRAM_"#, nil),
            ("Clerk", "auth", #"^CLERK_"#, nil),
            ("Auth.js", "auth", #"^(?:NEXTAUTH|AUTH)_"#, nil),
            ("Better Auth", "auth", #"^BETTER_AUTH_"#, nil),
            ("Auth0", "auth", #"^AUTH0_"#, nil),
            ("WorkOS", "auth", #"^WORKOS_"#, nil),
            ("Sign in with Google", "auth", #"^GOOGLE_(?:CLIENT|OAUTH)_"#, nil),
            ("Sign in with Apple", "auth", #"^APPLE_(?:CLIENT|TEAM|KEY|SERVICE)_"#, nil),
            ("Resend", "email", #"^RESEND_"#, nil),
            ("Postmark", "email", #"^POSTMARK_"#, nil),
            ("SendGrid", "email", #"^SENDGRID_"#, nil),
            ("Mailgun", "email", #"^MAILGUN_"#, nil),
            ("Loops", "email", #"^LOOPS_"#, nil),
            ("Email", "email", #"^(?:SMTP|MAIL|EMAIL)_"#, nil),
            ("Twilio", "messaging", #"^TWILIO_"#, nil),
            ("Apple push", "messaging", #"^APNS_"#, nil),
            ("Expo push", "messaging", #"^EXPO_(?:ACCESS|PUSH)_"#, nil),
            ("Slack", "messaging", #"^SLACK_"#, nil),
            ("Discord", "messaging", #"^DISCORD_"#, nil),
            ("Telegram", "messaging", #"^TELEGRAM_"#, nil),
            ("PostHog", "analytics", #"^POSTHOG_"#, #"posthog\.com(?![A-Za-z0-9_])"#),
            ("Mixpanel", "analytics", #"^MIXPANEL_"#, nil),
            ("Plausible", "analytics", #"^PLAUSIBLE_"#, nil),
            ("Segment", "analytics", #"^SEGMENT_"#, nil),
            ("Sentry", "monitoring", #"^SENTRY_"#, #"\.sentry\.io(?![A-Za-z0-9_])"#),
            ("Datadog", "monitoring", #"^(?:DD|DATADOG)_"#, nil),
            ("Axiom", "monitoring", #"^AXIOM_"#, nil),
            ("Better Stack", "monitoring", #"^(?:LOGTAIL|BETTERSTACK)_"#, nil),
            ("Vercel", "cloud", #"^VERCEL(?:_|$)"#, nil),
            ("Cloudflare", "cloud", #"^(?:CLOUDFLARE|CF)_"#, nil),
            ("Scaleway", "cloud", #"^SCW_"#, nil),
            ("Fly.io", "cloud", #"^FLY_"#, nil),
            ("GitHub", "apis", #"^GITHUB_"#, nil),
            ("Strava", "apis", #"^STRAVA_"#, #"strava\.com(?![A-Za-z0-9_])"#),
            ("Mapbox", "apis", #"^MAPBOX_"#, nil),
            ("Google Maps", "apis", #"^GOOGLE_MAPS_"#, nil),
        ]
        return list.map { ($0.0, $0.1, EnvPattern($0.2), $0.3.map { EnvPattern($0) }) }
    }()

    private static func serviceOf(_ item: EnvVar) -> (id: String, name: String, family: String, engine: String?) {
        let key = publicPattern.replacingFirst(in: item.key, with: "")
        let hit = EnvDetect.classify("\(item.key)=\(splitLines(item.value).first ?? "")")
        let kind = hit.flatMap { $0.kind == "ignore" ? nil : kindName[$0.kind] }
        if let known = named.first(where: { $0.key.test(key) || ($0.host?.test(item.value) ?? false) }) {
            // The engine is worth a word only when the value is an address of it: a Postgres URL under Supabase.
            let address = hit.map { ["scheme", "format", "port"].contains($0.via) } ?? false
            let engine = kind.flatMap { address && $0.name != known.name ? $0.name : nil }
            return (known.name, known.name, known.family, engine)
        }
        if let kind { return (kind.name, kind.name, kind.family, nil) }
        if appPattern.test(key) { return ("app", "App", "app", nil) }
        return ("", "", "other", nil)
    }

    /// GPU stays GPU; COCKPIT reads Cockpit.
    private static func titleCase(_ word: String) -> String {
        guard word.utf16.count > 3, let first = word.first else { return word }
        return String(first) + word.dropFirst().lowercased()
    }

    // MARK: The patterns

    private static let envFilePattern = EnvPattern(#"(?:^|/)(?:\.env(?:\.[A-Za-z0-9_.-]+)?|[A-Za-z0-9_.-]+\.env)$"#)
    private static let templatePattern = EnvPattern(#"\.(?:example|sample|template|dist|defaults)$"#)
    private static let assignPattern = EnvPattern(#"^[ \t]*(?:export[ \t]+)?([A-Za-z_][A-Za-z0-9_.-]*)[ \t]*=[ \t]*(.*)$"#)
    /// A line that is off: `# STRIPE_WEBHOOK_SECRET=whsec_…`. Upper case only, so prose with an "=" stays prose.
    private static let offPattern = EnvPattern(#"^[ \t]*#[ \t]*(?:export[ \t]+)?([A-Z_][A-Z0-9_]*)=(.*)$"#)
    private static let commentPattern = EnvPattern(#"^[ \t]*#"#)
    private static let hashesPattern = EnvPattern(#"^[ \t]*#+"#)
    private static let rulePattern = EnvPattern(#"^[\s=*~_#-]+|[\s=*~_#-]+$"#)
    private static let noteStartPattern = EnvPattern(#"[ \t]#"#)
    private static let commentStartPattern = EnvPattern(#"^[ \t]*#?[ \t]*"#)
    /// The app's own settings: where it runs and how it behaves.
    private static let appPattern = EnvPattern(
        #"^(?:APP_[A-Za-z0-9_]+|SITE_URL|BASE_URL|PUBLIC_URL|API_URL|ORIGIN|NODE_ENV|ENV|ENVIRONMENT|PORT|HOST|HOSTNAME|LOG_LEVEL|DEBUG|TZ|NEXT_TELEMETRY_DISABLED|SESSION_SECRET|JWT_SECRET|ENCRYPTION_KEY|CRON_SECRET|FEATURE_[A-Za-z0-9_]+|FLAG_[A-Za-z0-9_]+|RATE_LIMIT_[A-Za-z0-9_]+)$"#
    )
    private static let publicPattern = EnvPattern(#"^(?:NEXT_PUBLIC_|EXPO_PUBLIC_|VITE_|REACT_APP_|NUXT_PUBLIC_|GATSBY_)"#)
    private static let keySpacePattern = EnvPattern(#"[\s-]+"#)
    private static let keyOtherPattern = EnvPattern(#"[^A-Z0-9_]"#)
    private static let keyDigitsPattern = EnvPattern(#"^[0-9]+"#)
    private static let quoteNeedPattern = EnvPattern(#"[\s#"'`\\]"#)
    private static let secretKeyPattern = EnvPattern(
        #"(?:^|_)(?:KEY|SECRET|TOKEN|PASSWORD|PASSWD|PASS|PWD|PRIVATE|CREDENTIALS?|SALT|SIGNATURE|SIG|DSN|COOKIE|AUTH|SID)(?:_|$)"#, ignoreCase: true)
    private static let secretParamPattern = EnvPattern(
        #"([?&](?:password|pass|pwd|token|key|apikey|api_key|secret|sig|signature|auth)=)[^&#\s]+"#, ignoreCase: true)
    private static let pemPattern = EnvPattern(#"^-----BEGIN ([A-Z ]+)-----"#)
    /// `\z`, not `$`: JavaScript's `$` is the end of the text, ICU's also the place before a last line break.
    /// `.` crosses every line separator (a lone "\r", U+2028): no part of an address escapes its rule.
    private static let urlPattern = EnvPattern(#"^([a-z][a-z0-9+.:-]*://)(.*)\z"#, ignoreCase: true, dotAll: true)
    private static let pathPattern = EnvPattern(#"^(?:\.{0,2}/|~/)"#)
    private static let flagPattern = EnvPattern(#"^(?:true|false|yes|no|on|off)\z"#, ignoreCase: true)
    private static let numberPattern = EnvPattern(#"^[0-9]+(?:\.[0-9]+)?\z"#)
    private static let digitPattern = EnvPattern(#"[0-9]"#)
    private static let letterPattern = EnvPattern(#"[A-Za-z]"#)
    private static let spacePattern = EnvPattern(#"\s"#)
    private static let domainPattern = EnvPattern(#"^[a-z0-9.-]+\.[a-z]{2,}$"#)
    private static let kindPrefixPattern = EnvPattern(#"^(?:[a-z]{1,8}[_-]){1,3}"#)
    private static let liveKeyPattern = EnvPattern(#"^(?:sk|rk|pk)_live_"#)

    // MARK: Text, as JavaScript reads it

    /// The whitespace and line ends that JavaScript's `trim` takes off.
    private static let jsSpace = CharacterSet(
        charactersIn: "\t\n\u{0B}\u{0C}\r \u{A0}\u{1680}\u{2000}\u{2001}\u{2002}\u{2003}\u{2004}\u{2005}\u{2006}\u{2007}\u{2008}\u{2009}\u{200A}\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}\u{FEFF}")

    static func jsTrim(_ text: String) -> String {
        let scalars = text.unicodeScalars
        guard let start = scalars.firstIndex(where: { !jsSpace.contains($0) }), let end = scalars.lastIndex(where: { !jsSpace.contains($0) }) else {
            return ""
        }
        return String(scalars[start...end])
    }

    /// "\r\n" and a lone "\r" as "\n", as `text.replace(/\r\n?/g, "\n")`.
    private static func normalizeBreaks(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        var afterCR = false
        for scalar in text.unicodeScalars {
            if scalar == "\n", afterCR {
                afterCR = false
                continue
            }
            afterCR = scalar == "\r"
            out.append(afterCR ? "\n" : scalar)
        }
        return String(out)
    }

    /// `text.split("\n")`: on each "\n", the empty pieces kept.
    static func splitLines(_ text: String) -> [String] {
        text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { String($0) }
    }

    /// Every `target` in `text` replaced, as a string, from the left.
    private static func replaceLiteral(_ text: String, _ target: String, _ replacement: String) -> String {
        text.replacingOccurrences(of: target, with: replacement, options: .literal)
    }
}

// MARK: - The patterns of the web

/// A pattern of the web's, compiled once. They are constants: a test compiles every one of them.
struct EnvPattern: @unchecked Sendable {
    // An `NSRegularExpression` is immutable and safe to share between threads.
    let regex: NSRegularExpression

    init(_ pattern: String, ignoreCase: Bool = false, dotAll: Bool = false) {
        var options: NSRegularExpression.Options = []
        if ignoreCase { options.insert(.caseInsensitive) }
        if dotAll { options.insert(.dotMatchesLineSeparators) }
        do {
            regex = try NSRegularExpression(pattern: pattern, options: options)
        } catch {
            preconditionFailure("the pattern \(pattern) does not compile: \(error)")
        }
    }

    private func whole(_ text: String) -> NSRange { NSRange(location: 0, length: (text as NSString).length) }

    func test(_ text: String) -> Bool {
        regex.firstMatch(in: text, range: whole(text)) != nil
    }

    func firstRange(in text: String) -> NSRange? {
        regex.firstMatch(in: text, range: whole(text))?.range
    }

    /// The text of the first match.
    func firstMatch(in text: String) -> String? {
        firstRange(in: text).map { (text as NSString).substring(with: $0) }
    }

    /// The whole match and each group of the first match, a group that took no part as "". `nil`: no match.
    func groups(_ text: String) -> [String]? {
        guard let match = regex.firstMatch(in: text, range: whole(text)) else { return nil }
        let string = text as NSString
        return (0..<match.numberOfRanges).map { index in
            let range = match.range(at: index)
            return range.location == NSNotFound ? "" : string.substring(with: range)
        }
    }

    func replacingFirst(in text: String, with template: String) -> String {
        guard let match = regex.firstMatch(in: text, range: whole(text)) else { return text }
        let replacement = regex.replacementString(for: match, in: text, offset: 0, template: template)
        return (text as NSString).replacingCharacters(in: match.range, with: replacement)
    }

    func replacingAll(in text: String, with template: String) -> String {
        regex.stringByReplacingMatches(in: text, range: whole(text), withTemplate: template)
    }
}

extension String {
    /// The first `count` UTF-16 units, as JavaScript's `slice(0, count)`.
    fileprivate func utf16Prefix(_ count: Int) -> Substring {
        let end = utf16.index(utf16.startIndex, offsetBy: count, limitedBy: utf16.endIndex) ?? utf16.endIndex
        return self[..<end]
    }

    /// From the UTF-16 unit `start` to the end, as JavaScript's `slice(start)`.
    fileprivate func utf16Suffix(from start: Int) -> Substring {
        let begin = utf16.index(utf16.startIndex, offsetBy: start, limitedBy: utf16.endIndex) ?? utf16.endIndex
        return self[begin...]
    }
}

// MARK: - Which data store a line points to

/// The web's `env-detect.ts` (fitfight's `.context/env-detect/patterns.js`, 345 branches): one big regex whose
/// first matching branch says which data store a config line points to. Each branch here is its own pattern, tried
/// in the web's order, so the first one that matches is the web's. `groupByService` uses its kind and its way.
///
/// The ways, in the order of the priority:
///
///   1. config   compose images and engine names (`provider = "postgresql"`)
///   2. ignore   things that look like data stores but are not (QStash)
///   3. scheme   the value's URL scheme (`postgres://`), whatever the key is
///   4. format   connection strings without a scheme (libpq, ADO.NET, ODBC)
///   5. host     the provider's host name (`*.neon.tech`, `*.upstash.io`)
///   6. port     the default port of an engine (`localhost:5432`)
///   7. token    a provider's key prefix (`sb_secret_`, `AKIA...`)
///   8. path     a database file (`./dev.db`)
///   9. key      the key name, when the value says nothing (`PGHOST`, `REDIS_PASSWORD`)
enum EnvDetect {
    struct Branch: Sendable {
        let kind: String
        let via: String
        let pattern: EnvPattern
    }

    /// The kind and the way of the first branch that matches `line` (`KEY=value`). `nil`: none.
    static func classify(_ line: String) -> (kind: String, via: String)? {
        branches.first { $0.pattern.test(line) }.map { ($0.kind, $0.via) }
    }

    /// Every branch, in the web's order, compiled once on the first env file read.
    static let branches: [Branch] = sources.map {
        Branch(kind: $0.kind, via: $0.via, pattern: EnvPattern("^" + line + "(?:" + $0.source + ")", ignoreCase: true))
    }

    private static let word = #"[A-Za-z0-9]+_"#  //                       one word of a key, with its underscore
    private static let pre = "(?:\(word))*"  //                             any prefix: NEXT_PUBLIC_, beta2_, EU_
    private static let mid = "(?:\(word)){0,4}"  //                         up to four middle words: KV_[REST_API_]TOKEN
    private static let key = #"[A-Za-z_][A-Za-z0-9_.-]*"#  //              any key, dots for YAML (spring.datasource.url)
    private static let sep = #"["']?[ \t]*[=:][ \t]*["'\x60]?"#  //        = or :, quotes around key and value
    private static let scheme = #"(?:[a-z][a-z0-9+.-]*://)?"#
    private static let auth = #"(?:[^\s/@"'\x60]*@)?"#  //                  user:password@
    private static let sub = #"(?:[a-z0-9-]+\.)*"#  //                      subdomains
    private static let end = #"(?:[/:?#,;"'\x60\s]|$)"#  //                 where a host name stops
    private static let hostname = #"(?:\[[0-9a-f:.]+\]|[a-z0-9.-]+)"#
    private static let driver = #"(?:jdbc:(?:tc:)?|r2dbc:(?:pool:)?)?"#  // jdbc:postgresql, r2dbc:pool:postgresql
    private static let filled = #"[^\s"'\x60]"#  //                         a value that is not empty
    private static let line = #"[ \t]*(?:-[ \t]*)?(?:export[ \t]+)?["']?"#
    /// ADO.NET and ODBC `Key=value;` pairs before the one that decides.
    private static let pairs = #"(?:[a-z ]+=[^;"'\x60]*;[ \t]*)*"#

    /// Suffixes that every engine's keys share: REDIS_HOST, MONGO_PASSWORD, DB_NAME.
    private static let s = [
        "URL", "URI", "URLS", "DSN", "HOST", "HOSTNAME", "HOSTS", "SERVER", "SERVERS", "ADDR", "ADDRESS",
        "ENDPOINT", "ENDPOINTS", "NODE", "NODES", "PORT", "SOCKET", "SOCKET_PATH",
        "USER", "USERNAME", "LOGIN", "UID", "PASSWORD", "PASS", "PASSWD", "PWD", "SECRET", "API_KEY",
        "TOKEN", "AUTH_TOKEN", "ACCESS_TOKEN", "CREDENTIALS",
        "NAME", "DB", "DATABASE", "DBNAME", "DB_NAME", "SCHEMA", "CATALOG",
        "CONNECTION", "CONNECTION_STRING", "CONNECTION_URL", "CONNECTION_URI", "CONN", "CONN_STR",
        "CONN_STRING", "CONNSTR", "SSL", "SSLMODE", "SSL_MODE", "TLS", "CA", "CA_CERT", "CA_FILE", "CERT",
        "REGION", "CLUSTER", "INSTANCE",
    ].joined(separator: "|")
    private static let store = [
        "BUCKET", "BUCKET_NAME", "BUCKETS", "ENDPOINT", "ENDPOINT_URL", "URL", "HOST", "PORT", "REGION",
        "ACCESS_KEY", "ACCESS_KEY_ID", "SECRET", "SECRET_KEY", "SECRET_ACCESS_KEY", "KEY_ID",
        "APPLICATION_KEY", "APPLICATION_KEY_ID", "ACCOUNT_ID", "ACCOUNT", "TOKEN", "API_TOKEN",
        "PUBLIC_URL", "CDN_URL", "FORCE_PATH_STYLE", "PATH_STYLE", "USE_SSL", "ROOT_USER",
        "ROOT_PASSWORD", "USER", "PASSWORD", "DOMAIN", "PREFIX",
    ].joined(separator: "|")

    /// Each branch's kind, way and pattern (without the start of the line that every branch shares), in order.
    static let sources: [(kind: String, via: String, source: String)] = {
        var list: [(kind: String, via: String, source: String)] = []
        func add(_ kind: String, _ via: String, _ source: String) { list.append((kind, via, source)) }
        // A value branch matches the key and its `=` first.
        func value(_ kind: String, _ via: String, _ v: String) { add(kind, via, Self.key + sep + v) }
        func scheme(_ kind: String, _ alts: String) { value(kind, "scheme", driver + "(?:\(alts))" + #"(?:\+[a-z0-9_]+)?://"#) }
        func host(_ kind: String, _ h: String) { value(kind, "host", Self.scheme + auth + sub + "(?:\(h))" + end) }
        func port(_ kind: String, _ ports: String) { value(kind, "port", Self.scheme + auth + hostname + ":(?:\(ports))" + end) }
        func key(_ kind: String, _ core: String, _ suffix: String) { add(kind, "key", pre + "(?:\(core))_" + mid + "(?:\(suffix))" + sep + filled) }
        func exactKey(_ kind: String, _ k: String) { add(kind, "key", pre + "(?:\(k))" + sep + filled) }
        // Prefixed labels: DigitalOcean `db-postgresql-nyc3-1234-do-user-1-0.b.db.ondigitalocean.com`, Aiven `pg-1a2b-proj.a.aivencloud.com`.
        func labelled(_ kind: String, _ labels: String, _ domain: String) { host(kind, "(?:\(labels))" + #"-[a-z0-9-]+\."# + sub + domain) }
        let s = Self.s
        let store = Self.store

        // ── 1. config: compose images and engine names ──────────────────────────
        // `image: postgres:16`, `image: ghcr.io/x/pgvector:pg16`, the last path segment decides.
        let images: [(String, String)] = [
            ("postgres", "postgres|postgresql|postgis|pgvector|timescaledb|timescaledb-ha|paradedb|cockroach|yugabyte|pglite"),
            ("mysql", "mysql|mysql-server|mariadb|percona|percona-server|tidb"),
            ("sqlserver", "mssql/server|mssql-server-linux|azure-sql-edge"),
            ("oracle", "oracle-xe|oracle-free|database/free|database/enterprise|database/express"),
            ("mongodb", "mongo|mongodb-community-server|mongodb-enterprise-server|mongodb-atlas-local|ferretdb"),
            ("redis", "redis|redis-stack|redis-stack-server|valkey|keydb|dragonfly|garnet"),
            ("memcached", "memcached"),
            ("clickhouse", "clickhouse|clickhouse-server"),
            ("cassandra", "cassandra|scylla"),
            ("neo4j", "neo4j|memgraph"),
            ("couchbase", "couchbase|couchbase-server"),
            ("couchdb", "couchdb"),
            ("arangodb", "arangodb"),
            ("rethinkdb", "rethinkdb"),
            ("elasticsearch", "elasticsearch"),
            ("opensearch", "opensearch"),
            ("meilisearch", "meilisearch"),
            ("typesense", "typesense"),
            ("qdrant", "qdrant"),
            ("weaviate", "weaviate"),
            ("chroma", "chroma"),
            ("milvus", "milvus|milvus-standalone"),
            ("influxdb", "influxdb"),
            ("questdb", "questdb"),
            ("surrealdb", "surrealdb"),
            ("edgedb", "edgedb|gel"),
            ("sqlite", "libsql-server|sqld"),
            ("pocketbase", "pocketbase"),
            ("s3", "minio|seaweedfs|garage"),
            ("aws", "localstack"),
            ("dynamodb", "dynamodb-local"),
            ("azure_storage", "azurite"),
            ("gcs", "fake-gcs-server"),
            ("cosmosdb", "azure-cosmos-emulator"),
            ("etcd", "etcd"),
            ("consul", "consul"),
            ("rabbitmq", "rabbitmq"),
            ("kafka", "kafka|cp-kafka|cp-server|redpanda"),
            ("nats", "nats"),
            ("mqtt", "mosquitto|emqx"),
            ("pulsar", "pulsar"),
        ]
        for (kind, names) in images {
            add(kind, "config", "image" + sep + #"(?:[a-z0-9.-]+(?::[0-9]+)?/)*"# + "(?:\(names))" + #"(?:[:@"'\x60\s]|$)"#)
        }

        // `provider = "postgresql"` (Prisma), `dialect: "mysql"` (Drizzle, Sequelize),
        // `client: 'pg'` (Knex), `DB_CONNECTION=pgsql` (Laravel), `ENGINE: django.db.backends.postgresql`.
        let engineKey =
            "(?:" + pre
            + "(?:DB|DATABASE|TYPEORM|SQL)_(?:CONNECTION|DRIVER|TYPE|ENGINE|DIALECT|CLIENT|PROVIDER|ADAPTER|VENDOR)|provider|dialect|client|driver|adapter|engine|type|vendor)"
        let engines: [(String, String)] = [
            ("postgres", #"postgres|postgresql|pg|pgsql|psql|cockroachdb|pglite|neon-http|neon-serverless|vercel-postgres|postgres-js|node-postgres|aws-data-api-pg|django\.db\.backends\.postgresql(?:_psycopg2)?|django\.contrib\.gis\.db\.backends\.postgis"#),
            ("mysql", #"mysql|mysql2|mariadb|mysqli|pdo_mysql|planetscale|tidb|singlestore|django\.db\.backends\.mysql"#),
            ("sqlite", #"sqlite|sqlite3|better-sqlite3|libsql|turso|d1|d1-http|bun:sqlite|expo-sqlite|durable-sqlite|django\.db\.backends\.sqlite3"#),
            ("sqlserver", #"sqlserver|mssql|tedious|sqlsrv|mssql-django|django\.db\.backends\.mssql"#),
            ("oracle", #"oracle|oracledb|oci8|django\.db\.backends\.oracle"#),
            ("mongodb", #"mongodb|mongo|mongoose"#),
        ]
        for (kind, names) in engines {
            add(kind, "config", engineKey + sep + "(?:\(names))" + #"(?:["'\x60\s,]|$)"#)
        }

        // ── 2. ignore: looks like a data store, is not ──────────────────────────
        host("ignore", #"qstash[a-z0-9.-]*\.upstash\.io"#)
        exactKey("ignore", #"ELASTIC_APM_[A-Za-z0-9_]+|SENTRY_[A-Za-z0-9_]+"#)

        // ── 3. scheme: the value says what it is ────────────────────────────────
        scheme("postgres", #"postgres|postgresql|pgsql|pg|psql|postgis|timescale|timescaledb|cockroach|cockroachdb|yugabyte|yugabytedb|ecto|prisma\+postgres|pglite"#)
        scheme("redshift", "redshift|redshift-serverless")
        scheme("mysql", "mysql|mysqlx|mysql2|mariadb|tidb|singlestore|memsql|vitess|planetscale|aurora-mysql|aurora")
        scheme("sqlserver", "sqlserver|mssql|tds|azuresql|azure-sql")
        value("oracle", "scheme", driver + #"oracle(?:\+[a-z0-9_]+)?:(?://|thin:|oci:)"#)
        value("sqlite", "scheme", driver + #"(?:sqlite3?|libsql|sqlitecloud)(?:\+[a-z0-9_]+)?:"#)
        value("duckdb", "scheme", driver + #"(?:duckdb(?:\+[a-z0-9_]+)?:|motherduck:|md:[a-z_])"#)
        value("h2", "scheme", #"jdbc:h2:"#)
        scheme("mongodb", "mongodb|mongo")
        scheme("redis", "redis|rediss|valkey|valkeys|redis-sentinel|redis-cluster|keydb|dragonfly")
        scheme("memcached", "memcache|memcached")
        scheme("clickhouse", "clickhouse|clickhouses|ch|chs")
        scheme("cassandra", "cassandra|scylla|scylladb|cql|astra")
        scheme("neo4j", "neo4j|bolt|memgraph")
        scheme("couchbase", "couchbase|couchbases")
        scheme("couchdb", "couchdb|couch")
        scheme("arangodb", "arangodb|arango")
        scheme("rethinkdb", "rethinkdb")
        scheme("elasticsearch", "elasticsearch|elastic|es")
        scheme("opensearch", "opensearch")
        scheme("meilisearch", "meilisearch|meili")
        scheme("typesense", "typesense")
        scheme("influxdb", "influxdb|influx|influxdb2|flux")
        scheme("surrealdb", "surrealdb|surreal|surrealkv|rocksdb|tikv")
        scheme("edgedb", "edgedb|gel")
        scheme("snowflake", "snowflake")
        scheme("bigquery", "bigquery|bq")
        scheme("databricks", "databricks")
        scheme("trino", "trino|presto")
        scheme("druid", "druid")
        scheme("athena", "awsathena|athena")
        scheme("hive", "hive|impala|sparksql")
        scheme("db2", "db2|ibm_db_sa|ibmi")
        scheme("hana", "hana")
        scheme("teradata", "teradata|teradatasql")
        scheme("vertica", "vertica")
        scheme("firebird", "firebird|firebirdsql")
        scheme("etcd", "etcd|etcd3")
        scheme("consul", "consul")
        scheme("lancedb", "db|lancedb")
        scheme("prisma_accelerate", "prisma")
        scheme("dynamodb", "dynamodb")
        scheme("s3", "s3|s3a|s3n|r2|b2|minio|oss|obs|cos|ibmcos|wasabi|spaces|tigris")
        scheme("gcs", "gs|gcs")
        scheme("azure_storage", "az|abfs|abfss|wasb|wasbs|adl|azure|azblob")
        scheme("cloudinary", "cloudinary")
        scheme("files", "sftp|ftp|ftps|scp|webdav|webdavs|smb|nfs|hdfs|webhdfs")
        scheme("rabbitmq", "amqp|amqps|rabbitmq")
        scheme("activemq", #"activemq|stomp|stomp\+ssl"#)
        scheme("kafka", "kafka")
        scheme("nats", "nats|tls-nats")
        scheme("mqtt", "mqtt|mqtts")
        scheme("pulsar", "pulsar")
        scheme("sqs", "sqs")
        scheme("servicebus", "sb")
        scheme("beanstalkd", "beanstalk|beanstalkd")

        // ── 4. format: connection strings without a scheme ──────────────────────
        value("postgres", "format", #"(?:(?:host|hostaddr|port|dbname|user|password|sslmode|sslrootcert|application_name|connect_timeout|options|target_session_attrs)=[^\s"'\x60]*[ \t]+)+(?:host|hostaddr|port|dbname|user|password|sslmode)="#)
        value("mysql", "format", #"[^\s@"'\x60]*@(?:tcp|unix)\("#)
        value("postgres", "format", pairs + #"driver[ \t]*=[ \t]*\{?[^};"'\x60]*(?:postgres|psql)"#)
        value("mysql", "format", pairs + #"driver[ \t]*=[ \t]*\{?[^};"'\x60]*(?:mysql|mariadb)"#)
        value("sqlserver", "format", pairs + #"driver[ \t]*=[ \t]*\{?[^};"'\x60]*(?:sql server|odbc driver [0-9]+|sqlncli|msodbcsql)"#)
        value("snowflake", "format", pairs + #"driver[ \t]*=[ \t]*\{?[^};"'\x60]*snowflake"#)
        value("oracle", "format", pairs + #"driver[ \t]*=[ \t]*\{?[^};"'\x60]*oracle"#)
        value("db2", "format", pairs + #"driver[ \t]*=[ \t]*\{?[^};"'\x60]*(?:db2|ibm)"#)
        // PHP PDO: `mysql:host=localhost;dbname=app`.
        value("mysql", "format", #"mysql:(?:host|dbname|unix_socket|port)="#)
        value("postgres", "format", #"pgsql:(?:host|dbname|port)="#)
        value("sqlserver", "format", #"(?:sqlsrv|dblib|mssql):(?:server|host|database|dbname)="#)
        value("oracle", "format", #"oci:dbname="#)
        value("firebird", "format", #"firebird:dbname="#)
        value("sqlite", "format", pairs + #"data source[ \t]*=[ \t]*[^;"'\x60]*\.(?:db|sqlite3?|db3)"#)
        value("cosmosdb", "format", pairs + #"accountendpoint[ \t]*=[ \t]*https://[^;"'\x60]*documents\.azure\.com"#)
        value("azure_storage", "format", pairs + #"(?:defaultendpointsprotocol|accountname|blobendpoint|usedevelopmentstorage|sharedaccesssignature)[ \t]*="#)
        value("servicebus", "format", pairs + #"endpoint[ \t]*=[ \t]*sb://"#)
        value("postgres", "format", pairs + #"(?:host|hostname)[ \t]*=[^;"'\x60]*;"#)
        value("sqlserver", "format", pairs + #"(?:initial catalog|trusted_connection|integrated security|trustservercertificate|multipleactiveresultsets|persist security info)[ \t]*="#)
        value("sqlserver", "format", pairs + #"(?:server|data source|address|addr|network address)[ \t]*=[ \t]*(?:tcp:|np:|lpc:|\(localdb\)|[^;"'\x60]*\\|[^;"'\x60]*,1433|[^;"'\x60]*database\.windows\.net)"#)
        value("db", "format", pairs + #"(?:server|data source)[ \t]*=[^;"'\x60]*;"#)
        value("questdb", "format", #"(?:https?|tcps?)::addr="#)
        value("db", "format", #"[^\s"'\x60]*/cloudsql/[a-z0-9-]+:[a-z0-9-]+:[a-z0-9-]+"#)

        // ── 5. host: the provider's host name ───────────────────────────────────
        // Specific before general: Supabase Storage before the Supabase API, Upstash Vector before Upstash Redis.
        host("s3", #"[a-z0-9]+\.supabase\.(?:co|in)/storage/v1"#)
        host("postgres", #"db\.[a-z0-9]+\.supabase\.(?:co|in)|pooler\.supabase\.(?:com|co)"#)
        host("supabase", #"supabase\.(?:co|in)"#)
        host("upstash_vector", #"[a-z0-9-]+-vector\.upstash\.io"#)
        host("upstash_search", #"[a-z0-9-]+-search\.upstash\.io"#)
        host("kafka", #"[a-z0-9-]+-kafka\.upstash\.io"#)
        labelled("postgres", "db-postgresql", #"db\.ondigitalocean\.com"#)
        labelled("mysql", "db-mysql", #"db\.ondigitalocean\.com"#)
        labelled("redis", "db-redis|db-valkey", #"db\.ondigitalocean\.com"#)
        labelled("mongodb", "db-mongodb", #"(?:db|mongo)\.ondigitalocean\.com"#)
        labelled("opensearch", "db-opensearch", #"db\.ondigitalocean\.com"#)
        labelled("kafka", "db-kafka", #"db\.ondigitalocean\.com"#)
        labelled("postgres", "pg", #"aivencloud\.com"#)
        labelled("mysql", "mysql", #"aivencloud\.com"#)
        labelled("redis", "redis|valkey", #"aivencloud\.com"#)
        labelled("kafka", "kafka", #"aivencloud\.com"#)
        labelled("opensearch", "opensearch", #"aivencloud\.com"#)
        labelled("clickhouse", "clickhouse", #"aivencloud\.com"#)
        labelled("cassandra", "cassandra", #"aivencloud\.com"#)
        labelled("influxdb", "influx", #"aivencloud\.com"#)
        host("redis", #"upstash\.io|redis-cloud\.com|redislabs\.com|redis\.cache\.windows\.net|redisenterprise\.cache\.azure\.net|cache\.amazonaws\.com|kv\.vercel-storage\.com|dragonflydb\.cloud|redis\.railway\.internal|[a-z0-9-]*-(?:redis|keyvalue)\.render\.com"#)
        host("postgres", #"neon\.tech|neon\.build|postgres\.vercel-storage\.com|postgres\.database\.azure\.com|postgres\.database\.chinacloudapi\.cn|cockroachlabs\.cloud|tsdb\.cloud\.timescale\.com|timescale\.com|postgresbridge\.com|crunchydata\.com|[a-z0-9-]*-postgres\.render\.com|postgres\.railway\.internal|thenile\.dev|xata\.sh|db\.prisma\.io|ybdb\.io|yugabyte\.cloud|tembo\.io|elephantsql\.com|pgedge\.io"#)
        host("mysql", #"psdb\.cloud|mysql\.database\.azure\.com|tidbcloud\.com|singlestore\.com|mysql\.railway\.internal|[a-z0-9-]*-mysql\.render\.com"#)
        host("sqlserver", #"database\.windows\.net|sql\.azuresynapse\.net|database\.chinacloudapi\.cn|database\.usgovcloudapi\.net"#)
        host("mongodb", #"mongodb\.net|mongo\.cosmos\.azure\.com|docdb(?:-elastic)?\.amazonaws\.com|mongodb\.railway\.internal"#)
        host("cosmosdb", #"documents\.azure\.com|cosmos\.azure\.com"#)
        host("sqlite", #"turso\.io|turso\.tech|sqlite\.cloud|sqlitecloud\.io"#)
        host("clickhouse", #"clickhouse\.cloud|altinity\.cloud|tinybird\.co|doublecloud\.(?:tech|com)"#)
        host("cassandra", #"astra\.datastax\.com|cassandra\.[a-z0-9-]+\.amazonaws\.com|scylladb\.com"#)
        host("neo4j", #"neo4j\.io|graphenedb\.com|memgraph\.cloud"#)
        host("couchbase", #"cloud\.couchbase\.com"#)
        host("couchdb", #"cloudant\.com|cloudant\.appdomain\.cloud"#)
        host("arangodb", #"arangodb\.cloud|arango\.ai"#)
        host("elasticsearch", #"es\.io|elastic-cloud\.com|elastic\.cloud|found\.io|bonsai\.io|bonsaisearch\.net|searchly\.com|qbox\.io"#)
        host("opensearch", #"es\.amazonaws\.com|aoss\.amazonaws\.com"#)
        host("meilisearch", #"meilisearch\.io|meilisearch\.com|meili\.dev"#)
        host("typesense", #"typesense\.net"#)
        host("algolia", #"algolia\.net|algolianet\.com|algolia\.io"#)
        host("qdrant", #"qdrant\.io|qdrant\.tech"#)
        host("pinecone", #"pinecone\.io"#)
        host("weaviate", #"weaviate\.network|weaviate\.cloud|weaviate\.io|semi\.network"#)
        host("chroma", #"trychroma\.com"#)
        host("milvus", #"zillizcloud\.com|zilliz\.com"#)
        host("turbopuffer", #"turbopuffer\.com"#)
        host("lancedb", #"lancedb\.com"#)
        host("vespa", #"vespa-cloud\.com|vespa-app\.cloud"#)
        host("influxdb", #"influxdata\.com|influxdb\.io"#)
        host("dynamodb", #"dynamodb\.(?:[a-z0-9-]+\.)?amazonaws\.com"#)
        host("firestore", #"firebaseio\.com|firebasedatabase\.app|firestore\.googleapis\.com|datastore\.googleapis\.com"#)
        host("gcs", #"storage\.googleapis\.com|storage\.cloud\.google\.com|firebasestorage\.app|firebasestorage\.googleapis\.com|appspot\.com"#)
        host("s3", #"s3[.-](?:[a-z0-9-]+\.)*amazonaws\.com(?:\.cn)?|r2\.cloudflarestorage\.com|r2\.dev|digitaloceanspaces\.com|backblazeb2\.com|wasabisys\.com|linodeobjects\.com|s3\.[a-z0-9-]+\.scw\.cloud|storage\.dev|tigris\.dev|storjshare\.io|filebase\.com|idrivee2(?:-[0-9]+)?\.com|cloud-object-storage\.appdomain\.cloud|objectstorage\.[a-z0-9-]+\.oraclecloud\.com|oss-[a-z0-9-]+\.aliyuncs\.com|cos\.[a-z0-9-]+\.myqcloud\.com|storage\.yandexcloud\.net|your-objectstorage\.com|contabostorage\.com|cellar-c2\.services\.clever-cloud\.com"#)
        host("azure_storage", #"(?:blob|dfs|file|queue|table)\.core\.windows\.net|blob\.storage\.azure\.net"#)
        host("vercel_blob", #"blob\.vercel-storage\.com"#)
        host("cloudinary", #"cloudinary\.com"#)
        host("uploadthing", #"utfs\.io|ufs\.sh|uploadthing\.com"#)
        host("bunny_storage", #"storage\.bunnycdn\.com"#)
        host("convex", #"convex\.cloud|convex\.site"#)
        host("fauna", #"fauna\.com"#)
        host("hasura", #"hasura\.app"#)
        host("appwrite", #"appwrite\.io|appwrite\.global"#)
        host("pocketbase", #"pockethost\.io"#)
        host("nhost", #"nhost\.run"#)
        host("instantdb", #"instantdb\.com"#)
        host("snowflake", #"snowflakecomputing\.(?:com|cn)"#)
        host("databricks", #"cloud\.databricks\.com|azuredatabricks\.net|gcp\.databricks\.com"#)
        host("bigquery", #"bigquery\.googleapis\.com"#)
        host("redshift", #"redshift(?:-serverless)?\.amazonaws\.com"#)
        host("athena", #"athena\.[a-z0-9-]+\.amazonaws\.com"#)
        host("prisma_accelerate", #"prisma-data\.net"#)
        host("rabbitmq", #"cloudamqp\.com|lavinmq\.com|mq\.[a-z0-9-]+\.amazonaws\.com"#)
        host("kafka", #"confluent\.cloud|kafka\.[a-z0-9-]+\.amazonaws\.com|redpanda\.com|warpstream\.com"#)
        host("sqs", #"sqs\.[a-z0-9-]+\.amazonaws\.com|queue\.amazonaws\.com"#)
        host("servicebus", #"servicebus\.windows\.net"#)
        host("nats", #"ngs\.global"#)
        host("mqtt", #"hivemq\.cloud|emqxsl\.com|iot\.[a-z0-9-]+\.amazonaws\.com"#)
        host("pubsub", #"pubsub\.googleapis\.com"#)

        // ── 6. port: the default port of an engine ──────────────────────────────
        // Left out on purpose: 3000, 4000, 8000, 8080, 9000 (web servers, PHP-FPM and MinIO share them).
        port("supabase", "54321")
        port("postgres", "5432|5433|5434|6432|6543|54322|26257|8812")
        port("redshift", "5439")
        port("mysql", "3306|3307|33060")
        port("sqlserver", "1433|1434")
        port("oracle", "1521|1522")
        port("mongodb", "27017|27018|27019")
        port("redis", "6379|6380|26379")
        port("memcached", "11211")
        port("clickhouse", "8123|9440")
        port("cassandra", "9042|9142")
        port("neo4j", "7687|7474|7473")
        port("couchdb", "5984|6984")
        port("couchbase", "8091|11210|18091")
        port("arangodb", "8529")
        port("rethinkdb", "28015")
        port("elasticsearch", "9200|9243")
        port("meilisearch", "7700")
        port("typesense", "8108")
        port("qdrant", "6333|6334")
        port("milvus", "19530")
        port("influxdb", "8086")
        port("etcd", "2379")
        port("consul", "8500")
        port("rabbitmq", "5672|5671|15672")
        port("kafka", "9092|9093|9094|29092")
        port("nats", "4222")
        port("mqtt", "1883|8883")
        port("pulsar", "6650|6651")

        // General hosts, after the ports: the engine is unknown unless the port told it.
        host("db", #"rds\.amazonaws\.com(?:\.cn)?|rds\.[a-z0-9-]+\.amazonaws\.com|db\.ondigitalocean\.com|aivencloud\.com|rlwy\.net|sql\.goog|database\.cloud\.ovh\.net"#)

        // ── 7. token: a provider's key prefix ───────────────────────────────────
        value("aws", "token", #"(?:AKIA|ASIA|AIDA|AROA|ANPA|ANVA)[A-Z0-9]{16}(?:["'\x60\s]|$)"#)
        value("supabase", "token", #"sb_(?:secret|publishable)_"#)
        value("vercel_blob", "token", #"vercel_blob_rw_"#)
        value("mysql", "token", #"pscale_(?:pw|tkn|oauth)_"#)
        value("postgres", "token", #"napi_[a-z0-9]{20,}|xau_[a-z0-9]{10,}"#)
        value("pinecone", "token", #"pcsk_"#)
        value("convex", "token", #"(?:prod|dev|preview|project):[a-z0-9-]+\|"#)
        value("gcp", "token", #"\{[ \t]*\\?"type\\?"[ \t]*:[ \t]*\\?"service_account|eyJ0eXBlIjoic2VydmljZV9hY2NvdW50|eyJ0eXBlIjogInNlcnZpY2VfYWNjb3Vu|ewogICJ0eXBlIjogInNlcnZpY2VfYWNjb3Vu"#)

        // ── 8. path: a database file ────────────────────────────────────────────
        value("sqlite", "path", #"(?:file:)?[^\s"'\x60?;]*\.(?:sqlite3?|db3?|s3db|sl3)(?:[?"'\x60\s]|$)|:memory:"#)
        value("duckdb", "path", #"[^\s"'\x60?;]*\.(?:duckdb|ddb)(?:[?"'\x60\s]|$)"#)

        // ── 9. key: the key name, when the value says nothing ───────────────────
        // Providers first, then engines, then the general DB_ / DATABASE_ words last.
        exactKey("dynamodb", "AWS_ENDPOINT_URL_DYNAMODB")
        exactKey("s3", "AWS_ENDPOINT_URL_S3")
        exactKey("aws", "AWS_(?:ACCESS_KEY_ID|SECRET_ACCESS_KEY|SESSION_TOKEN|REGION|DEFAULT_REGION|PROFILE|ENDPOINT_URL|ROLE_ARN|WEB_IDENTITY_TOKEN_FILE)")
        key("supabase", "SUPABASE", "URL|API_URL|ANON_KEY|SERVICE_ROLE_KEY|SERVICE_KEY|SECRET_KEY|PUBLISHABLE_KEY|KEY|PROJECT_REF|PROJECT_ID|PROJECT_URL|JWT_SECRET|DB_PASSWORD|DB_URL|DIRECT_DB_URL|DATABASE_URL|ACCESS_TOKEN")
        key("convex", "CONVEX", "URL|DEPLOYMENT|DEPLOY_KEY|SITE_URL|ADMIN_KEY")
        key("hasura", "HASURA|HASURA_GRAPHQL", "ENDPOINT|URL|ADMIN_SECRET|DATABASE_URL|METADATA_DATABASE_URL")
        key("appwrite", "APPWRITE", "ENDPOINT|PROJECT|PROJECT_ID|API_KEY|KEY|DATABASE_ID|BUCKET_ID|URL")
        key("pocketbase", "POCKETBASE|PB", "URL|HOST|ADMIN_EMAIL|ADMIN_PASSWORD|TOKEN")
        key("nhost", "NHOST", "SUBDOMAIN|REGION|BACKEND_URL|ADMIN_SECRET|URL")
        key("instantdb", "INSTANT|INSTANTDB", "APP_ID|ADMIN_TOKEN")
        key("fauna", "FAUNA|FAUNADB", "SECRET|KEY|DOMAIN|ENDPOINT|URL|DB")
        key("prisma_accelerate", "PRISMA_ACCELERATE|ACCELERATE", "URL|API_KEY|KEY")
        key("postgres", "XATA", "API_KEY|BRANCH|DATABASE_URL|DB_URL|WORKSPACE")
        key("postgres", "NEON", "\(s)|API_KEY|PROJECT_ID|BRANCH_ID|BRANCH|ENDPOINT_ID|ROLE")
        key("mysql", "PLANETSCALE|PSCALE", "\(s)|ORG|BRANCH|SERVICE_TOKEN|SERVICE_TOKEN_ID|SERVICE_TOKEN_NAME")
        key("sqlite", "TURSO|LIBSQL|SQLITE|SQLITECLOUD|D1|CLOUDFLARE_D1", "\(s)|AUTH_TOKEN|DATABASE_ID|DATABASE_NAME|PATH|FILE|DB_PATH|DB_FILE|ORG|ORGANIZATION|API_TOKEN|ID")
        exactKey("sqlite", "DB_FILE|DB_PATH|DATABASE_PATH|DATABASE_FILE|DATABASE_FILENAME|SQLITE_DB")
        key("duckdb", "MOTHERDUCK|DUCKDB", "TOKEN|DATABASE|DB|PATH|FILE|URL")
        key("cloudflare_kv", "CLOUDFLARE_KV|CF_KV|KV_NAMESPACE|WORKERS_KV", "ID|NAMESPACE_ID|NAMESPACE|BINDING")
        key("upstash_vector", "UPSTASH_VECTOR", "REST_URL|REST_TOKEN|REST_READONLY_TOKEN|URL|TOKEN")
        key("upstash_search", "UPSTASH_SEARCH", "REST_URL|REST_TOKEN|REST_READONLY_TOKEN|URL|TOKEN")
        key(
            "redis", "REDIS|REDISCLOUD|REDISTOGO|REDISGREEN|REDIS_TLS|UPSTASH_REDIS|KV|VALKEY|KEYDB|DRAGONFLY|ELASTICACHE|MEMORYSTORE|GARNET",
            "\(s)|REST_URL|REST_TOKEN|REST_API_URL|REST_API_TOKEN|READ_ONLY_TOKEN|REST_API_READ_ONLY_TOKEN|TLS_URL|SENTINELS|SENTINEL_HOSTS|CLUSTER_NODES|PREFIX|KEY_PREFIX")
        key("memcached", "MEMCACHE|MEMCACHED|MEMCACHIER|MEMCACHEDCLOUD", "SERVERS|SERVER|URL|HOST|PORT|USERNAME|PASSWORD")
        key("mongodb", "MONGO|MONGODB|MONGOHQ|MONGOLAB|DOCUMENTDB|DOCDB|FERRETDB", "\(s)|AUTH_SOURCE|AUTHSOURCE|REPLICA_SET|INITDB_ROOT_USERNAME|INITDB_ROOT_PASSWORD|INITDB_DATABASE")
        key("cosmosdb", "COSMOS|COSMOSDB|AZURE_COSMOS|AZURE_COSMOSDB", "\(s)|KEY|ACCOUNT_KEY|PRIMARY_KEY|DATABASE_NAME|CONTAINER|CONTAINER_NAME")
        key("azure_storage", "AZURE_STORAGE|AZURE_BLOB|AZURE_BLOB_STORAGE|STORAGE_ACCOUNT|AZURE_TABLE", "CONNECTION_STRING|ACCOUNT|ACCOUNT_NAME|ACCOUNT_KEY|KEY|ACCESS_KEY|SAS_TOKEN|SAS|CONTAINER|CONTAINER_NAME|URL|ENDPOINT|NAME")
        exactKey("vercel_blob", "BLOB_READ_WRITE_TOKEN|BLOB_STORE_ID|BLOB_BASE_URL|VERCEL_BLOB_[A-Za-z0-9_]+")
        key("cloudinary", "CLOUDINARY", "URL|CLOUD_NAME|API_KEY|API_SECRET|UPLOAD_PRESET|FOLDER")
        key("uploadthing", "UPLOADTHING", "TOKEN|SECRET|APP_ID|URL")
        key("bunny_storage", "BUNNY|BUNNYCDN|BUNNY_STORAGE", "STORAGE_ZONE|STORAGE_ZONE_NAME|STORAGE_API_KEY|STORAGE_PASSWORD|STORAGE_REGION|STORAGE_HOST|ZONE|ZONE_NAME|API_KEY|PASSWORD")
        key("firestore", "FIREBASE|FIRESTORE|FIREBASE_ADMIN|FIREBASE_DATABASE", "PROJECT_ID|DATABASE_URL|DATABASE_ID|DATABASE|EMULATOR_HOST|PRIVATE_KEY|CLIENT_EMAIL|SERVICE_ACCOUNT|SERVICE_ACCOUNT_KEY|SERVICE_ACCOUNT_JSON|SERVICE_ACCOUNT_BASE64|CREDENTIALS|URL")
        key("gcs", "GCS|GCP_STORAGE|GOOGLE_CLOUD_STORAGE|GOOGLE_STORAGE|CLOUD_STORAGE|FIREBASE_STORAGE", store)
        exactKey("gcp", "GOOGLE_APPLICATION_CREDENTIALS(?:_JSON|_BASE64)?|GOOGLE_CLOUD_PROJECT|GCLOUD_PROJECT|GCP_PROJECT|GCP_PROJECT_ID|GOOGLE_PROJECT_ID|GCP_SERVICE_ACCOUNT(?:_KEY|_JSON)?|GOOGLE_SERVICE_ACCOUNT(?:_KEY|_JSON|_EMAIL)?|GCP_CREDENTIALS|GOOGLE_CREDENTIALS|GOOGLE_PRIVATE_KEY|GOOGLE_CLIENT_EMAIL")
        key("dynamodb", "DYNAMO|DYNAMODB|AWS_DYNAMODB|DDB", "TABLE|TABLE_NAME|TABLES|TABLE_PREFIX|ENDPOINT|ENDPOINT_URL|URL|REGION|ACCESS_KEY_ID|SECRET_ACCESS_KEY|LOCAL_ENDPOINT")
        key("elasticsearch", "ELASTIC|ELASTICSEARCH|ES|ELASTIC_CLOUD|BONSAI|SEARCHLY|FOUNDELASTICSEARCH", "\(s)|CLOUD_ID|API_KEY_ID|INDEX|INDEX_NAME|INDEX_PREFIX|CA_FINGERPRINT|CERT_FINGERPRINT")
        key("opensearch", "OPENSEARCH|AOSS|AWS_OPENSEARCH", "\(s)|INDEX|INDEX_NAME|INDEX_PREFIX|INITIAL_ADMIN_PASSWORD")
        key("meilisearch", "MEILI|MEILISEARCH", "\(s)|HTTP_ADDR|MASTER_KEY|KEY|ADMIN_KEY|SEARCH_KEY|INDEX|ENV")
        key("typesense", "TYPESENSE", "\(s)|PROTOCOL|ADMIN_API_KEY|SEARCH_ONLY_API_KEY|SEARCH_API_KEY|COLLECTION")
        key("algolia", "ALGOLIA", "APP_ID|APPLICATION_ID|API_KEY|ADMIN_KEY|ADMIN_API_KEY|SEARCH_KEY|SEARCH_API_KEY|SEARCH_ONLY_API_KEY|WRITE_API_KEY|INDEX|INDEX_NAME")
        key("qdrant", "QDRANT", "\(s)|KEY|GRPC_PORT|COLLECTION|COLLECTION_NAME|CLUSTER_URL")
        key("pinecone", "PINECONE", "API_KEY|ENVIRONMENT|ENV|INDEX|INDEX_NAME|HOST|INDEX_HOST|NAMESPACE|PROJECT_ID|CONTROLLER_HOST|URL")
        key("weaviate", "WEAVIATE", "\(s)|KEY|SCHEME|GRPC_HOST|HTTP_HOST|CLUSTER_URL|REST_ENDPOINT|GRPC_ENDPOINT|CLASS|COLLECTION|INDEX")
        key("chroma", "CHROMA|CHROMADB|CHROMA_SERVER", "\(s)|TENANT|COLLECTION|COLLECTION_NAME|AUTH_CREDENTIALS|CLIENT_AUTH_CREDENTIALS|SERVER_HOST|SERVER_HTTP_PORT|PATH|PERSIST_DIRECTORY")
        key("milvus", "MILVUS|ZILLIZ", "\(s)|COLLECTION|COLLECTION_NAME|CLOUD_URI|CLOUD_API_KEY")
        key("lancedb", "LANCEDB|LANCE", "URI|URL|API_KEY|REGION|DB|PATH|TABLE|HOST_OVERRIDE")
        key("turbopuffer", "TURBOPUFFER|TPUF", "API_KEY|NAMESPACE|REGION|URL|BASE_URL")
        key("vespa", "VESPA", "ENDPOINT|URL|CERT|KEY|TENANT|APPLICATION|CLOUD_SECRET_TOKEN")
        key(
            "cassandra", "ASTRA|ASTRA_DB|ASTRADB|CASSANDRA|SCYLLA|SCYLLADB|KEYSPACES|AWS_KEYSPACES|DATASTAX",
            "\(s)|APPLICATION_TOKEN|API_ENDPOINT|KEYSPACE|NAMESPACE|DATABASE_ID|ID|SECURE_CONNECT_BUNDLE|SECURE_BUNDLE_PATH|CONTACT_POINTS|DATACENTER|LOCAL_DC|DC|COLLECTION")
        key("neo4j", "NEO4J|NEO4J_AURA|AURA|MEMGRAPH", "\(s)|AUTH|BOLT_URL|INSTANCEID|INSTANCENAME")
        key("couchbase", "COUCHBASE|CB|CAPELLA", "\(s)|BUCKET|BUCKET_NAME|SCOPE|COLLECTION")
        key("couchdb", "COUCHDB|COUCH|CLOUDANT", "\(s)|APIKEY")
        key("arangodb", "ARANGO|ARANGODB", "\(s)|ROOT_PASSWORD")
        key("rethinkdb", "RETHINK|RETHINKDB", s)
        key("surrealdb", "SURREAL|SURREALDB|SURREAL_DB", "\(s)|NS|NAMESPACE")
        key("edgedb", "EDGEDB|GEL", "\(s)|INSTANCE|SECRET_KEY|BRANCH|CLIENT_TLS_SECURITY|CLOUD_PROFILE")
        key("etcd", "ETCD", "\(s)|ENDPOINTS|ROOT_PASSWORD")
        key("consul", "CONSUL", "\(s)|HTTP_ADDR|HTTP_TOKEN|DATACENTER")
        key("influxdb", "INFLUX|INFLUXDB|INFLUXDB_V2|INFLUXDB3|DOCKER_INFLUXDB_INIT", "\(s)|ORG|ORGANIZATION|ORG_ID|BUCKET|ADMIN_TOKEN|MEASUREMENT")
        key("questdb", "QUESTDB|QDB", "\(s)|CLIENT_CONF|PG_USER|PG_PASSWORD")
        key("clickhouse", "CLICKHOUSE|TINYBIRD", "\(s)|HTTP_PORT|NATIVE_PORT|SECURE|HOST_URL|API_URL|API_HOST|KEY_ID|KEY_SECRET")
        key("snowflake", "SNOWFLAKE|SNOWSQL", "\(s)|ACCOUNT|ACCOUNT_ID|ACCOUNT_IDENTIFIER|WAREHOUSE|ROLE|PRIVATE_KEY|PRIVATE_KEY_PATH|PRIVATE_KEY_PASSPHRASE|AUTHENTICATOR|ACCOUNTNAME|SCHEMANAME|WAREHOUSENAME|ROLENAME")
        key("bigquery", "BIGQUERY|BQ|GCP_BIGQUERY|GOOGLE_BIGQUERY", "PROJECT|PROJECT_ID|DATASET|DATASET_ID|LOCATION|TABLE|TABLE_ID|CREDENTIALS|CREDENTIALS_JSON|KEYFILE|KEY_FILE|SERVICE_ACCOUNT|SERVICE_ACCOUNT_KEY|KEY|KEY_JSON")
        key("databricks", "DATABRICKS", "HOST|SERVER_HOSTNAME|HTTP_PATH|TOKEN|ACCESS_TOKEN|CLIENT_ID|CLIENT_SECRET|WAREHOUSE_ID|CATALOG|SCHEMA|CLUSTER_ID|ACCOUNT_ID|URL|WORKSPACE_URL")
        key("redshift", "REDSHIFT", "\(s)|CLUSTER_ID|CLUSTER_IDENTIFIER|WORKGROUP|WORKGROUP_NAME|IAM_ROLE")
        key("athena", "ATHENA|AWS_ATHENA", "DATABASE|WORKGROUP|OUTPUT_LOCATION|S3_OUTPUT|S3_STAGING_DIR|CATALOG|REGION|RESULTS_BUCKET")
        key("trino", "TRINO|PRESTO|STARBURST", s)
        key("druid", "DRUID", "\(s)|BROKER_URL|ROUTER_URL|COORDINATOR_URL")
        key("hive", "HIVE|IMPALA|SPARK_THRIFT", s)
        key("db2", "DB2|IBM_DB2|DB2INST1", "\(s)|INSTANCE")
        key("hana", "HANA|SAP_HANA", s)
        key("teradata", "TERADATA|TD", s)
        key("vertica", "VERTICA", s)
        key("firebird", "FIREBIRD|ISC", s)
        key("rabbitmq", "RABBITMQ|RABBIT|AMQP|CLOUDAMQP|LAVINMQ", "\(s)|VHOST|DEFAULT_USER|DEFAULT_PASS|DEFAULT_VHOST|ERLANG_COOKIE")
        key(
            "kafka", "KAFKA|CONFLUENT|REDPANDA|MSK|UPSTASH_KAFKA|WARPSTREAM",
            "\(s)|BROKERS|BROKER|BOOTSTRAP_SERVERS|BOOTSTRAP|SASL_USERNAME|SASL_PASSWORD|SASL_MECHANISM|SECURITY_PROTOCOL|API_SECRET|CLIENT_ID|GROUP_ID|TOPIC|REST_URL")
        key("nats", "NATS", "\(s)|CREDS|NKEY|SEED|JWT")
        key("mqtt", "MQTT|HIVEMQ|EMQX|MOSQUITTO", "\(s)|BROKER|BROKER_URL|CLIENT_ID|TOPIC")
        key("pulsar", "PULSAR", "\(s)|SERVICE_URL|WEB_SERVICE_URL|TENANT|NAMESPACE|TOPIC")
        key("sqs", "SQS|AWS_SQS", "QUEUE_URL|QUEUE|QUEUE_NAME|URL|ENDPOINT|REGION")
        key("servicebus", "SERVICEBUS|SERVICE_BUS|AZURE_SERVICEBUS|AZURE_SERVICE_BUS|EVENTHUB|EVENT_HUB|AZURE_EVENTHUB", "\(s)|NAMESPACE|QUEUE|QUEUE_NAME|TOPIC|KEY|KEY_NAME|SHARED_ACCESS_KEY")
        key("pubsub", "PUBSUB|GCP_PUBSUB|GOOGLE_PUBSUB", "PROJECT|PROJECT_ID|TOPIC|SUBSCRIPTION|EMULATOR_HOST|ENDPOINT")
        key("activemq", "ACTIVEMQ|ARTEMIS|STOMP", "\(s)|BROKER_URL")
        key("beanstalkd", "BEANSTALK|BEANSTALKD", s)
        key("files", "SFTP|FTP|FTPS|WEBDAV|SMB|NFS|HDFS", "\(s)|ROOT|PATH|PRIVATE_KEY|KEY|DIR|DIRECTORY|REMOTE_PATH")
        key(
            "s3", "S3|R2|B2|SPACES|DO_SPACES|MINIO|WASABI|TIGRIS|OBJECT_STORAGE|OBJECT_STORE|STORJ|LINODE_OBJECT|SCALEWAY_S3|SUPABASE_S3|BUCKETEER|CELLAR|BACKBLAZE|FILEBASE|IDRIVE|CONTABO",
            store)
        key("s3", "STORAGE", "BUCKET|BUCKET_NAME|ENDPOINT|ENDPOINT_URL|ACCESS_KEY|ACCESS_KEY_ID|SECRET_KEY|SECRET_ACCESS_KEY|REGION|FORCE_PATH_STYLE")
        exactKey("s3", "BUCKET|BUCKET_NAME|BUCKET_ID")
        exactKey("sqlserver", "SA_PASSWORD|MSSQL_SA_PASSWORD|MSSQL_PID")
        key("sqlserver", "MSSQL|SQLSERVER|SQL_SERVER|AZURE_SQL|AZURESQL|SYNAPSE", "\(s)|INSTANCE_NAME|ENCRYPT|TRUST_SERVER_CERTIFICATE")
        exactKey("sqlserver", "SQLCONNSTR_[A-Za-z0-9_]+|SQLAZURECONNSTR_[A-Za-z0-9_]+")
        exactKey("mysql", "MYSQLCONNSTR_[A-Za-z0-9_]+")
        exactKey("postgres", "POSTGRESQLCONNSTR_[A-Za-z0-9_]+")
        key("oracle", "ORACLE|ORACLEDB|OCI_DB|AUTONOMOUS_DB", "\(s)|SID|SERVICE_NAME|CONNECT_STRING|CONNECTSTRING|TNS_ADMIN|TNSNAMES|WALLET_LOCATION|WALLET_PASSWORD|PWD")
        exactKey("oracle", "TNS_ADMIN|ORACLE_SID|ORACLE_HOME|ORACLE_PWD")
        key(
            "mysql", "MYSQL|MARIADB|MYSQLX|AURORA_MYSQL|TIDB|SINGLESTORE|MEMSQL|PERCONA|VITESS",
            "\(s)|ROOT_PASSWORD|RANDOM_ROOT_PASSWORD|ALLOW_EMPTY_PASSWORD|ROOT_HOST|UNIX_PORT|TCP_PORT|SOCK")
        exactKey(
            "postgres",
            "PG(?:HOST|HOSTADDR|PORT|DATABASE|USER|PASSWORD|PASSFILE|SERVICE|SERVICEFILE|SSLMODE|SSLCERT|SSLKEY|SSLROOTCERT|OPTIONS|APPNAME|CONNECT_TIMEOUT|TARGETSESSIONATTRS|CHANNELBINDING|GSSENCMODE)|PGBOUNCER_[A-Za-z0-9_]+")
        key(
            "postgres",
            "POSTGRES|POSTGRESQL|PG|PSQL|PGSQL|PGBOUNCER|SUPAVISOR|TIMESCALE|TIMESCALEDB|COCKROACH|COCKROACHDB|CRDB|YUGABYTE|YSQL|RDS_POSTGRES|AURORA_POSTGRES|CLOUDSQL_POSTGRES|ALLOYDB|PGVECTOR|PARADEDB|NILE|PRISMA_POSTGRES",
            "\(s)|INITDB_ARGS|HOST_AUTH_METHOD|POOLING|NON_POOLING|UNPOOLED|NO_SSL|PRISMA_URL|SSLROOTCERT|SSLCERT|SSLKEY")
        exactKey("db", "INSTANCE_CONNECTION_NAME|CLOUD_SQL_CONNECTION_NAME|CLOUDSQL_CONNECTION_NAME|INSTANCE_UNIX_SOCKET|DB_SOCKET_PATH|CLOUD_SQL_INSTANCE")
        exactKey("db", "DIRECT_URL|DIRECT_DATABASE_URL|POOLED_URL|POOLER_URL|SHADOW_DATABASE_URL|CONNECTIONSTRINGS__[A-Za-z0-9_]+|CUSTOMCONNSTR_[A-Za-z0-9_]+|DATABASE|DBNAME|DB_NAME")
        key(
            "db",
            "[A-Za-z0-9]*DB|[A-Za-z0-9]*DATABASE|DATASOURCE|DATA_SOURCE|JDBC|R2DBC|SQL|RDBMS|RDS|AURORA|CLOUDSQL|CLOUD_SQL|PRIMARY_DB|REPLICA_DB|READ_REPLICA|WRITER_DB|READER_DB|TYPEORM|KNEX|SEQUELIZE|PRISMA|DRIZZLE|KYSELY|MIKRO_ORM|ECTO",
            "\(s)|URL_NON_POOLING|NON_POOLING|UNPOOLED|POOL_URL|DIRECT_URL|JDBC_URL|REPLICA_URL|READ_URL|WRITE_URL")
        add("db", "key", "DSN" + sep + filled)
        return list
    }()
}
