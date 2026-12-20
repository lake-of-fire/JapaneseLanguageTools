import Foundation
import SQLite3

let SQLITE_TRANSIENT_SWIFT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

struct IndexError: Error {
    let message: String
}

func populateSQLiteFromCSV(csvPath: String, sqlitePath: String) throws {
    let text = try String(contentsOfFile: csvPath, encoding: .utf8)
    let lines = text.split(whereSeparator: \.isNewline)
    guard lines.first == "Term,Values", lines.count > 1 else {
        throw IndexError(message: "Expected a Term,Values header and at least one recording")
    }

    var db: OpaquePointer?
    defer { sqlite3_close(db) }
    func check(_ result: Int32, expecting expected: Int32 = SQLITE_OK) throws {
        guard result == expected else {
            throw IndexError(message: String(cString: sqlite3_errmsg(db)))
        }
    }
    func execute(_ sql: String) throws {
        try check(sqlite3_exec(db, sql, nil, nil, nil))
    }

    try check(sqlite3_open(sqlitePath, &db))
    try execute("BEGIN;")
    try execute("DROP TABLE IF EXISTS tofugu_audio_index;")
    // The term is the sole lookup key. Store the readings in that same B-tree.
    try execute("CREATE TABLE tofugu_audio_index (term TEXT PRIMARY KEY, values_csv TEXT NOT NULL) WITHOUT ROWID;")

    var stmt: OpaquePointer?
    let insert = "INSERT INTO tofugu_audio_index(term, values_csv) VALUES (?1, ?2);"
    try check(sqlite3_prepare_v2(db, insert, -1, &stmt, nil))
    defer { sqlite3_finalize(stmt) }

    for (offset, line) in lines.dropFirst().enumerated() {
        let parts = line.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false)
        let invalidRow = IndexError(message: "Invalid audio index row \(offset + 2)")
        guard parts.count == 2, !parts[0].isEmpty, !parts[0].contains("\"") else {
            throw invalidRow
        }
        // The source quotes the second field when it contains multiple readings.
        var readings = parts[1]
        if readings.first == "\"", readings.last == "\"" {
            readings = readings.dropFirst().dropLast()
        }
        guard !readings.contains("\""),
              !readings.split(separator: ",", omittingEmptySubsequences: false).contains(where: \.isEmpty) else {
            throw invalidRow
        }

        // Use a single canonical spelling for SQLite's bytewise primary key.
        let key = String(parts[0]).decomposedStringWithCanonicalMapping
        try check(sqlite3_bind_text(stmt, 1, key, -1, SQLITE_TRANSIENT_SWIFT))
        try check(sqlite3_bind_text(stmt, 2, String(readings), -1, SQLITE_TRANSIENT_SWIFT))
        try check(sqlite3_step(stmt), expecting: SQLITE_DONE)
        try check(sqlite3_reset(stmt))
    }

    try execute("COMMIT;")
    try execute("VACUUM;")
    print("Wrote \(lines.count - 1) rows to \(sqlitePath)")
}

let fm = FileManager.default
let root = URL(fileURLWithPath: fm.currentDirectoryPath)
let csvPath = root.appendingPathComponent("tofugu-audio-index.csv").path
let sqlitePath = root
    .appendingPathComponent("Sources/JapaneseLanguageTools/Resources/tofugu-audio-index.sqlite")
    .path

do {
    try populateSQLiteFromCSV(csvPath: csvPath, sqlitePath: sqlitePath)
} catch {
    fputs("Failed to build Tofugu index: \(error)\n", stderr)
    exit(EXIT_FAILURE)
}
