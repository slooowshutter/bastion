import BastionKit
import Foundation

/// Display only. The original server text stays in the result used by
/// copy, export, primary-key reads and attachments.
enum DataCellPresentation {
    static func columns(_ object: BNDataObject?, matching result: BNDataResult?) -> [BNDataColumn]? {
        guard let object, let result, !result.hasError, object.columns.count == result.columns.count else { return nil }
        var names = Set<String>()
        for (source, shown) in zip(object.columns, result.columns) {
            guard !source.name.isEmpty, names.insert(source.name).inserted,
                  source.name.utf8.elementsEqual(shown.name.utf8), source.type.utf8.elementsEqual(shown.type.utf8)
            else { return nil }
        }
        return object.columns
    }

    static func numeric(_ cell: BNDataCell, type: String) -> Bool {
        guard !cell.isNull, !cell.cut,
              type.lowercased().wholeMatch(of: /(?:smallint|integer|bigint|int[248]?|real|double precision|float[48]?|(?:numeric|decimal)(?:\([0-9]+(?:,\s*-?[0-9]+)?\))?)/) != nil
        else { return false }
        // An INTEGER column in SQLite can still contain ordinary text.
        return cell.text.wholeMatch(of: /[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?/) != nil
    }

    static func detail(_ cell: BNDataCell, type: String) -> String? {
        if cell.isNull { return "This cell is empty." }
        if cell.cut {
            guard cell.bytes > 0 else { return "Partial value. Total size unavailable." }
            let shown = cell.text.utf8.count
            if type.lowercased() == "blob" || shown >= cell.bytes { return "Partial value · \(cell.bytes) bytes total" }
            return "\(shown) of \(cell.bytes) bytes"
        }
        if cell.text.isEmpty { return "Empty string" }
        let name = type.lowercased()
        guard name == "text" || name.hasPrefix("character") || name.hasPrefix("varchar") else { return nil }
        let count = cell.text.count
        return count == 1 ? "1 character" : "\(count.formatted()) characters"
    }

    struct Time {
        let local: String
        let utc: String
    }

    // Only the explicit numeric offset of a complete ISO timestamp can
    // identify an instant. DateStyle can produce many other representations.
    static func time(_ cell: BNDataCell, type: String, zone: TimeZone = .autoupdatingCurrent) -> Time? {
        guard !cell.isNull, !cell.cut,
              type.lowercased().wholeMatch(of: /(?:timestamptz|timestamp(?:\([0-9]+\))? with time zone)/) != nil,
              let value = cell.text.wholeMatch(of: /([0-9]{4})-([0-9]{2})-([0-9]{2})[ T]([0-9]{2}):([0-9]{2}):([0-9]{2})(\.[0-9]+)?(Z|[+-][0-9]{2}(?::?[0-5][0-9])?)/)
        else { return nil }
        let offset = value.8
        let sign = offset.first == "-" ? -1 : 1
        let digits = offset.dropFirst().filter(\.isNumber)
        let hours = Int(digits.prefix(2)) ?? 0
        let minutes = Int(digits.dropFirst(2)) ?? 0
        let seconds = (hours * 60 + minutes) * 60 * sign
        guard sign > 0 || seconds != 0, let source = TimeZone(secondsFromGMT: seconds) else { return nil }
        var fields = DateComponents()
        fields.calendar = Calendar(identifier: .gregorian)
        fields.timeZone = source
        fields.year = Int(value.1)
        fields.month = Int(value.2)
        fields.day = Int(value.3)
        fields.hour = Int(value.4)
        fields.minute = Int(value.5)
        fields.second = Int(value.6)
        guard fields.isValidDate, let date = fields.date else { return nil }
        let local = date.formatted(Date.FormatStyle(date: .abbreviated, time: .complete, timeZone: zone))
        // Preserve the server's fractional precision without a floating-point round trip.
        let utc = String(date.formatted(.iso8601).dropLast()) + String(value.7 ?? "") + "Z"
        return Time(local: local, utc: utc)
    }
}
