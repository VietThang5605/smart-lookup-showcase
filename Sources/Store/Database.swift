import Foundation
import SQLite3

/// What went wrong in SQLite. Its messages name tables and columns, never stored text.
struct DatabaseError: Error, CustomStringConvertible {
    var description: String
}

enum Value: Equatable {
    case null
    case integer(Int)
    case real(Double)
    case text(String)

    init(_ text: String?) { self = text.map(Value.text) ?? .null }
    init(_ integer: Int?) { self = integer.map(Value.integer) ?? .null }

    var integer: Int? { if case .integer(let value) = self { value } else { nil } }
    var real: Double? { if case .real(let value) = self { value } else { nil } }
    var text: String? { if case .text(let value) = self { value } else { nil } }
}

/// One SQLite connection.
final class Database {
    private let handle: OpaquePointer

    init(at url: URL) throws {
        // Folder and file are readable only by this user, because they hold text the learner read.
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        var handle: OpaquePointer?
        let status = sqlite3_open_v2(url.path(percentEncoded: false), &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil)
        guard status == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw DatabaseError(description: "cannot open: \(String(cString: sqlite3_errstr(status)))")
        }
        self.handle = handle
        sqlite3_busy_timeout(handle, 1_000)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path(percentEncoded: false))
        try run("PRAGMA foreign_keys = ON")
        // Overwrites deleted text, which would otherwise stay readable in the file.
        try run("PRAGMA secure_delete = ON")
    }

    deinit { sqlite3_close(handle) }

    /// Runs one statement and returns its rows. Throws when there is more than one, because SQLite
    /// would ignore the rest.
    @discardableResult
    func run(_ sql: String, _ values: [Value] = []) throws -> [[Value]] {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        try sql.withCString { start in
            var rest: UnsafePointer<CChar>?
            try check(sqlite3_prepare_v2(handle, start, -1, &statement, &rest))
            if let rest, String(cString: rest).contains(where: { !$0.isWhitespace && $0 != ";" }) {
                throw DatabaseError(description: "more than one statement")
            }
        }
        for (index, value) in values.enumerated() {
            try check(bind(value, to: statement, at: Int32(index + 1)))
        }
        var rows: [[Value]] = []
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { return rows }
            guard status == SQLITE_ROW else { throw failure() }
            rows.append((0..<sqlite3_column_count(statement)).map { column(statement, $0) })
        }
    }

    /// All of `work` happens, or none of it.
    func transaction(_ work: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do {
            try work()
            try run("COMMIT")
        } catch {
            _ = try? run("ROLLBACK")
            throw error
        }
    }

    private func bind(_ value: Value, to statement: OpaquePointer?, at index: Int32) -> Int32 {
        switch value {
        case .null: return sqlite3_bind_null(statement, index)
        case .integer(let value): return sqlite3_bind_int64(statement, index, Int64(value))
        case .real(let value): return sqlite3_bind_double(statement, index, value)
        case .text(let value):
            // Tells SQLite to copy the text (SQLITE_TRANSIENT, which Swift cannot import).
            let copied = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            return sqlite3_bind_text(statement, index, value, Int32(value.utf8.count), copied)
        }
    }

    private func column(_ statement: OpaquePointer?, _ index: Int32) -> Value {
        switch sqlite3_column_type(statement, index) {
        case SQLITE_INTEGER: return .integer(Int(sqlite3_column_int64(statement, index)))
        case SQLITE_FLOAT: return .real(sqlite3_column_double(statement, index))
        case SQLITE_TEXT: return .text(String(cString: sqlite3_column_text(statement, index)))
        default: return .null
        }
    }

    private func check(_ status: Int32) throws {
        if status != SQLITE_OK { throw failure() }
    }

    private func failure() -> DatabaseError {
        DatabaseError(description: String(cString: sqlite3_errmsg(handle)))
    }
}
