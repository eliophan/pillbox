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

/// The shared lifecycle for transcript files before provider-specific parsing.
protocol SessionFile {
    var path: String { get }
    var modified: Date { get }
    var sessionID: String { get }
    var sourceID: String { get }
}

func scanSessionFiles<File: SessionFile>(
    _ files: [File], product: Product, environment: EngineEnvironment, terminalProducts: Set<String>,
    readLocation: @escaping (String) -> (cwd: String, marker: String)?,
    load: @escaping (File, Date) -> AgentSession?,
    loadDeferred: @escaping (File, Date) -> AgentSession?,
    retain: (Set<String>) -> Void
) -> (rows: [AgentSession], olderFiles: [OlderSessionFile]) {
    let now = environment.now()
    let cutoff = now.addingTimeInterval(-24 * 3600)
    var retained: Set<String> = []
    var rows: [AgentSession] = []
    var olderFiles: [OlderSessionFile] = []
    for file in files {
        if file.modified >= cutoff || environment.boundLiveSessionIDs.contains(file.sessionID) {
            retained.insert(file.path)
            if let row = load(file, now) { rows.append(row) }
        } else if terminalProducts.contains(product.rawValue) {
            olderFiles.append(OlderSessionFile(
                id: file.sessionID, product: product, sourceID: file.sourceID, modified: file.modified,
                location: { readLocation(file.path) }, load: { loadDeferred(file, now) }
            ))
        }
    }
    retain(retained)
    return (rows, olderFiles)
}
