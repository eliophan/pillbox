import Foundation

struct FileCache<Value> {
    private struct Entry {
        let modified: Date
        let size: Int
        let value: Value?
    }
    private var entries: [String: Entry] = [:]

    mutating func value(path: String, modified: Date, size: Int, load: () -> Value?) -> Value? {
        if let entry = entries[path], entry.modified == modified, entry.size == size { return entry.value }
        let value = load()
        entries[path] = Entry(modified: modified, size: size, value: value)
        return value
    }
    mutating func retain(_ paths: Set<String>) { entries = entries.filter { paths.contains($0.key) } }
}
