import Foundation

/// Local display only. Check the original value before truncating a label, and
/// render the result as plain text.
public enum ToolCallText {
    public static func sensitive(_ value: String) -> Bool {
        checked(value) != nil
    }

    public static func safe(_ value: String) -> String {
        checked(value) ?? value
    }

    /// The names and titles that were checked and hide nothing: each redraw of a window asks for all of them again.
    /// One that hides something is not kept here.
    nonisolated(unsafe) private static let plain = NSCache<NSString, NSNull>()

    private static func checked(_ value: String) -> String? {
        let short = value.utf8.count <= Limits.titleMaxBytes
        if short, plain.object(forKey: value as NSString) != nil { return nil }
        let words = omission(value)
        if short, words == nil { plain.setObject(NSNull(), forKey: value as NSString) }
        return words
    }

    private static func omission(_ value: String) -> String? {
        guard value.count <= Limits.toolCallMostShown else { return "Too long to display here." }
        let hidden = "Sensitive content hidden."
        var pending: [Any] = [value]
        var expectedStrings = 1, checkedStrings = 0
        while let node = pending.popLast() {
            if let object = node as? [String: Any] {
                for (key, child) in object {
                    if EnvFile.shown(EnvVar(line: 1, end: 1, key: key, value: "value"), template: false).hidden { return hidden }
                    pending.append(key)
                    pending.append(child)
                }
            } else if let list = node as? [Any] {
                pending += list
            } else if let text = node as? String {
                checkedStrings += 1
                if masked(text) { return hidden }
                // A decoded string can be another encoded payload. Inspect its
                // keys and values too, without rendering any partial result.
                let first = text.unicodeScalars.first { !$0.properties.isWhitespace }
                guard first == "{" || first == "[" || first == "\"" else { continue }
                do {
                    pending.append(try JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed))
                    expectedStrings += stringCount(text)
                } catch {
                    return "Incomplete or unreadable JSON."
                }
            }
        }
        // JSONSerialization can discard a duplicate key and its payload. Never
        // display the original if any quoted string went unchecked.
        return expectedStrings == checkedStrings ? nil : hidden
    }

    private static func stringCount(_ json: String) -> Int {
        var escaped = false, quotes = 0
        for scalar in json.unicodeScalars {
            if escaped { escaped = false }
            else if scalar == "\\" { escaped = true }
            else if scalar == "\"" { quotes += 1 }
        }
        return quotes / 2
    }

    // Each pattern is made once. A literal inside a function is read and compiled again at every call: with 47 chats to
    // read, that was 145 ms of each redraw of the Mac's window.
    nonisolated(unsafe) private static let secretName =
        /(?i)(?:^|[^\w])\.env\b|(?:^|[\s"'-])(?:\w+[_-])?(?:pass(?:word|wd)?|pwd|token|key|auth|secret|credentials?|cookie|signature|dsn|api[_-]?key)\b/
    nonisolated(unsafe) private static let connectionField =
        /(?i)\b(?:password|passwd|secret|token|key|host|dbname|authorization)\s*[:=]/
    nonisolated(unsafe) private static let binaryText = /(?i)^\s*(?:\\x[0-9a-f]*|x'[0-9a-f]*'?)\s*$/
    nonisolated(unsafe) private static let payload = /(?i)data:[^,\s]*,|<svg\b|-----BEGIN |(?:^|\s)(?:bearer|basic)\s+\S+/
    nonisolated(unsafe) private static let fileSignature = /iVBORw0KGgo|\/9j\/|R0lGOD|UklGR|JVBERi0|UEsDB/
    nonisolated(unsafe) private static let secretField =
        /(?i)(?:password|passwd|secret|token|(?:api|access|private)[_-]?key|authorization|credentials?)["']?\s*[:=]/
    nonisolated(unsafe) private static let tokenPrefix = /(?:^|[\s"'])(?:sk[-_]|gh[pousr]_|github_pat_|xox[baprs]-|eyJ[\w-]+\.)/
    nonisolated(unsafe) private static let urlAccount = /(?i)[a-z][a-z0-9+.-]*:\/\/[^\s]*@/

    private static func masked(_ value: String) -> Bool {
        unsafeForChat(value) || hasPrivateContent(value) || value.contains(secretName)
    }

    public static func unsafeForChat(_ text: String) -> Bool {
        text.contains("://") || text.contains(connectionField)
            || text.unicodeScalars.contains {
                $0.properties.isBidiControl || ($0.properties.generalCategory == .control && !$0.properties.isWhitespace)
            }
    }

    public static func hasPrivateContent(_ text: String) -> Bool {
        // The console's Postgres columns have no types. Check the string
        // representations of bytea and SQLite blobs as well as file signatures.
        if text.contains(binaryText) || text.contains(payload) || text.contains(fileSignature) { return true }
        if text.contains(secretField) || text.contains(tokenPrefix) { return true }
        return text.contains("://") && text.contains(urlAccount)
    }
}
