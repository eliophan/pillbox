import Foundation
import SQLite3

/// A strictly read-only SQLite connection. It never writes, and `query_only` makes the engine refuse writes too.
final class SQLiteReader {
    typealias Row = [SQLiteValue]

    enum Failure: Error { case unavailable, query(String) }

    private var db: OpaquePointer?

    init(path: String) throws {
        let uri = "file:" + path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)! + "?mode=ro"
        guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(db)
            db = nil
            throw Failure.unavailable
        }
        sqlite3_busy_timeout(db, 500)
        sqlite3_exec(db, "PRAGMA query_only = ON", nil, nil, nil)
    }

    deinit { sqlite3_close(db) }

    func rows(_ sql: String, _ binds: [SQLiteValue] = []) throws -> [Row] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw Failure.query(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }
        for (index, value) in binds.enumerated() {
            let position = Int32(index + 1)
            switch value {
            case .null: sqlite3_bind_null(statement, position)
            case .integer(let n): sqlite3_bind_int64(statement, position, n)
            case .text(let t): sqlite3_bind_text(statement, position, t, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            }
        }
        var result: [Row] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                result.append((0..<sqlite3_column_count(statement)).map { column in
                    switch sqlite3_column_type(statement, column) {
                    case SQLITE_INTEGER: .integer(sqlite3_column_int64(statement, column))
                    case SQLITE_TEXT: .text(String(cString: sqlite3_column_text(statement, column)))
                    default: .null
                    }
                })
            case SQLITE_DONE: return result
            default: throw Failure.query(String(cString: sqlite3_errmsg(db)))
            }
        }
    }
}

enum SQLiteValue: Equatable {
    case null, integer(Int64), text(String)

    var text: String? { if case .text(let t) = self { t } else { nil } }
    var integer: Int64? { if case .integer(let n) = self { n } else { nil } }
}
