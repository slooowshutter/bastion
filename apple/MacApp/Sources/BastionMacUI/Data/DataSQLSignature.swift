/// Built-in examples only. The console cannot resolve overloads or project functions.
struct DataSQLSignature: Equatable {
    let name: String
    let arguments: [String]
    let active: Int?
    let returns: String
    let doc: String
    let examples: [String]

    init?(_ key: String, sqlite: Bool, argument: Int, emptySlot: Bool = false) {
        var index = argument
        switch (sqlite, key) {
        case (_, "COUNT"):
            arguments = ["expression or *"]
            returns = sqlite ? "INTEGER" : "bigint"
            doc = "Counts non-null values. Use count(*) to count all rows."
        case (false, "SUM"):
            arguments = ["expression"]
            returns = "depends on input"
            doc = "Adds the non-null values."
        case (false, "AVG"):
            arguments = ["expression"]
            returns = "depends on input"
            doc = "Averages the non-null values."
        case (false, "COALESCE"):
            arguments = ["value", "more values…"]
            index = min(index, arguments.count - 1)
            returns = "common type"
            doc = "Returns the first non-null value."
        case (false, "NOW"):
            arguments = []
            returns = "timestamptz"
            doc = "Gives the start time of the current transaction."
        case (false, "DATE_TRUNC"):
            arguments = ["field text", "source timestamptz", "[time_zone text]"]
            returns = "timestamptz"
            doc = "Truncates a time to the start of a unit such as 'day', 'week' or 'month'."
        case (false, "TO_CHAR"):
            arguments = ["value timestamptz", "format text"]
            returns = "text"
            doc = "Formats a time or number as text. Try 'YYYY-MM-DD' for a date."
        case (false, "JSONB_BUILD_OBJECT"):
            arguments = ["key", "value"]
            index %= arguments.count
            returns = "jsonb"
            doc = "Builds a JSON object from repeating key and value pairs."
        case (false, "JSONB_AGG"):
            arguments = ["expression"]
            returns = "jsonb"
            doc = "Collects values into a JSON array."
        case (false, "STRING_AGG"):
            arguments = ["value text", "delimiter text"]
            returns = "text"
            doc = "Joins non-null values with the delimiter."
        case (false, "GENERATE_SERIES"):
            arguments = ["start timestamptz", "stop timestamptz", "step interval"]
            returns = "SETOF timestamptz"
            doc = "Produces one row per step. Try interval '1 day' for a daily series."
        case (false, "GEN_RANDOM_UUID"):
            arguments = []
            returns = "uuid"
            doc = "Creates a random version 4 UUID."
        case (true, "IFNULL"):
            arguments = ["X", "Y"]
            returns = "any"
            doc = "Returns Y when X is null, otherwise X."
        case (true, "STRFTIME"):
            arguments = ["format", "[time-value]", "[modifiers…]"]
            index = min(index, arguments.count - 1)
            returns = "TEXT"
            doc = "Formats a time. Try '%Y-%m-%d' for a date."
        case (true, "DATETIME"):
            arguments = ["[time-value]", "[modifiers…]"]
            index = min(index, arguments.count - 1)
            returns = "TEXT"
            doc = "Returns a date and time as text."
        case (true, "JSON_EXTRACT"):
            arguments = ["JSON", "path", "[more paths…]"]
            index = min(index, arguments.count - 1)
            returns = "any"
            doc = "Reads a JSON value or an array of values for multiple paths."
        case (true, "GROUP_CONCAT"):
            arguments = ["value", "[separator]"]
            returns = "TEXT"
            doc = "Joins non-null values using a comma by default."
        default: return nil
        }
        name = key.lowercased()
        active = arguments.indices.contains(index) ? index : nil
        switch (emptySlot, key, argument) {
        case (true, "DATE_TRUNC", 0): examples = ["'day'", "'week'", "'month'", "'year'", "'hour'"]
        case (true, "TO_CHAR", 1): examples = ["'YYYY-MM-DD'", "'Dy DD Mon'", "'HH24:MI'"]
        case (true, "GENERATE_SERIES", 2): examples = ["interval '1 day'", "interval '1 week'"]
        case (true, "STRFTIME", 0): examples = ["'%Y-%m-%d'"]
        default: examples = []
        }
    }
}
