import Foundation

/// A folder is a byte prefix including its delimiter. Redis permits arbitrary
/// bytes, a key named like its folder, and names that are empty or end in ":".
struct RedisKeyTree {
    enum Row: Equatable, Identifiable {
        case folder(Data, count: Int)
        case key(Data)

        enum ID: Hashable {
            case folder(Data)
            case key(Data)
        }

        var id: ID {
            switch self {
            case .folder(let prefix, _): .folder(prefix)
            case .key(let name): .key(name)
            }
        }
    }

    let rows: [Row]

    struct Folder: Identifiable {
        let id: Data
        let count: Int
    }

    var folders: [Folder] {
        rows.compactMap {
            guard case .folder(let prefix, let count) = $0 else { return nil }
            return Folder(id: prefix, count: count)
        }
    }

    init(keys: [Data], prefix: Data) {
        let separator = UInt8(ascii: ":")
        let sorted = Set(keys.filter { $0.starts(with: prefix) }).sorted { $0.lexicographicallyPrecedes($1) }
        var rows: [Row] = []
        var index = 0
        while index < sorted.count {
            let key = sorted[index]
            guard let colon = key.dropFirst(prefix.count).firstIndex(of: separator) else {
                rows.append(.key(key))
                index += 1
                continue
            }
            let start = key[...colon]
            var end = index + 1
            while end < sorted.count, sorted[end].starts(with: start) { end += 1 }
            // Sorted endpoints give the common prefix without building a nested
            // tree for a long key with many delimiters.
            let common = zip(key, sorted[end - 1]).prefix(while: { $0 == $1 }).count
            let folder = key.prefix(common)
            let count = folder.lastIndex(of: separator).map { folder.distance(from: folder.startIndex, to: $0) + 1 } ?? start.count
            rows.append(.folder(Data(key.prefix(count)), count: end - index))
            index = end
        }
        self.rows = rows
    }
}
