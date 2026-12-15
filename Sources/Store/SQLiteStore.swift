import Foundation
import LookupCore

/// Keeps **Lookup History** and **Vocabulary Entries** in a SQLite file on this Mac.
@MainActor
public final class SQLiteStore: LookupHistoryStore {
    /// The steps that build the schema, in order. The file records how many it has had. To change
    /// the schema, add a step of one statement; never edit or remove one, because files already have it.
    package static let schema = ["""
        CREATE TABLE lookups (
            id INTEGER PRIMARY KEY,
            selection TEXT NOT NULL,
            selection_start INTEGER,
            sentence TEXT,
            context TEXT,
            expression TEXT NOT NULL,
            part_of_speech TEXT NOT NULL,
            ipa TEXT NOT NULL,
            explanation TEXT NOT NULL,
            app_name TEXT NOT NULL,
            app_bundle_id TEXT,
            looked_up_at REAL NOT NULL -- seconds since 1970
        )
        """, """
        CREATE TABLE vocabulary_entries (
            id INTEGER PRIMARY KEY,
            expression TEXT NOT NULL COLLATE NOCASE,
            part_of_speech TEXT NOT NULL,
            ipa TEXT NOT NULL,
            explanation TEXT NOT NULL,
            created_at REAL NOT NULL
        )
        """, """
        CREATE TABLE encounters (
            id INTEGER PRIMARY KEY,
            entry_id INTEGER NOT NULL REFERENCES vocabulary_entries(id) ON DELETE CASCADE,
            sentence TEXT NOT NULL,
            selection TEXT NOT NULL,
            selection_start INTEGER,
            context TEXT,
            app_name TEXT NOT NULL,
            app_bundle_id TEXT,
            encountered_at REAL NOT NULL,
            UNIQUE (entry_id, sentence)
        )
        """,
        "ALTER TABLE lookups ADD COLUMN matched_entry_id INTEGER REFERENCES vocabulary_entries(id) ON DELETE SET NULL",
        "ALTER TABLE lookups ADD COLUMN compared_with TEXT",
        "ALTER TABLE lookups ADD COLUMN context_selection_start INTEGER",
        "ALTER TABLE lookups ADD COLUMN context_selection_end INTEGER",
        "ALTER TABLE lookups ADD COLUMN illustration TEXT",
        "ALTER TABLE lookups ADD COLUMN translation TEXT",
        // Every lookup before this step was explained at B1.
        "ALTER TABLE lookups ADD COLUMN level TEXT NOT NULL DEFAULT 'B1'"]

    private let url: URL
    private let schema: [String]
    private var opened: Database?

    /// The file is opened, and created if needed, on first use. After a failure the next use tries again.
    public convenience init(at url: URL) {
        self.init(at: url, schema: Self.schema)
    }

    package init(at url: URL, schema: [String]) {
        self.url = url
        self.schema = schema
    }

    public func add(_ record: LookupRecord) throws -> StoredLookup.ID {
        let database = try database()
        try database.run(
            "INSERT INTO lookups (\(Self.columns)) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
            [
                .text(record.selection), Value(record.selectionStart), Value(record.sentence), Value(record.context),
                .text(record.meaning.expression), .text(record.meaning.partOfSpeech), .text(record.meaning.ipa),
                .text(record.meaning.explanation),
                .text(record.sourceApp.name), Value(record.sourceApp.bundleID), .real(record.date.timeIntervalSince1970),
                Value(record.matchedEntry), Value(record.comparedWith),
                Value(record.selectionInContext?.lowerBound), Value(record.selectionInContext?.upperBound),
                Value(record.aids[.illustration]), Value(record.aids[.translation]), .text(record.level.rawValue),
            ]
        )
        guard let id = try database.run("SELECT last_insert_rowid()").first?.first?.integer else {
            throw DatabaseError(description: "the new row has no ID")
        }
        return id
    }

    public func keep(_ text: String, as aid: Aid, with lookup: StoredLookup.ID) throws {
        let column = switch aid {
        case .illustration: "illustration"
        case .translation: "translation"
        }
        try database().run("UPDATE lookups SET \(column) = ? WHERE id = ?", [.text(text), .integer(lookup)])
    }

    public func latest(matching key: ReuseKey) throws -> LookupRecord? {
        try database().run(
            // IS also matches NULL with NULL.
            """
            SELECT \(Self.columns) FROM lookups
            WHERE selection = ?1 AND selection_start IS ?2 AND sentence IS ?3 AND (?4 IS NULL OR context = ?4) AND level = ?5
            ORDER BY id DESC LIMIT 1
            """,
            [.text(key.selection), Value(key.selectionStart), Value(key.sentence), Value(key.context), .text(key.level.rawValue)]
        ).first.map(Self.record)
    }

    public func lookups() throws -> [StoredLookup] {
        try database().run("SELECT \(Self.columns), id FROM lookups ORDER BY id").map { row in
            StoredLookup(id: row[18].integer ?? 0, record: Self.record(row))
        }
    }

    public func numberOfLookups(of expression: String) throws -> Int {
        try database().run("SELECT COUNT(*) FROM lookups WHERE expression = ? COLLATE NOCASE", [.text(expression)])
            .first?.first?.integer ?? 0
    }

    public func deleteLookups(_ ids: [StoredLookup.ID]) throws {
        let database = try database()
        try database.transaction {
            for id in ids { try database.run("DELETE FROM lookups WHERE id = ?", [.integer(id)]) }
        }
    }

    public func deleteLookups(before date: Date) throws -> Int {
        let database = try database()
        try database.run("DELETE FROM lookups WHERE looked_up_at < ?", [.real(date.timeIntervalSince1970)])
        return try database.run("SELECT changes()").first?.first?.integer ?? 0
    }

    public func deleteAllLookups() throws {
        try database().run("DELETE FROM lookups")
    }

    private static let columns = """
        selection, selection_start, sentence, context, expression, part_of_speech, ipa, explanation, \
        app_name, app_bundle_id, looked_up_at, matched_entry_id, compared_with, \
        context_selection_start, context_selection_end, illustration, translation, level
        """

    private static func record(_ row: [Value]) -> LookupRecord {
        let start = row[13].integer, end = row[14].integer
        return LookupRecord(
            selection: row[0].text ?? "", selectionStart: row[1].integer, sentence: row[2].text, context: row[3].text,
            // Nil for lookups from before these columns.
            selectionInContext: start.flatMap { start in end.flatMap { start <= $0 ? start..<$0 : nil } },
            sourceApp: SourceApp(name: row[8].text ?? "", bundleID: row[9].text),
            level: row[17].text.flatMap(Level.init) ?? .b1,
            meaning: Meaning(
                expression: row[4].text ?? "", partOfSpeech: row[5].text ?? "",
                ipa: row[6].text ?? "", explanation: row[7].text ?? ""
            ),
            matchedEntry: row[11].integer, comparedWith: row[12].text,
            aids: [Aid.illustration: row[15].text, .translation: row[16].text].compactMapValues { $0 },
            date: Date(timeIntervalSince1970: row[10].real ?? 0)
        )
    }

    func database() throws -> Database {
        if let opened { return opened }
        let database = try Database(at: url)
        try database.transaction {
            let done = try database.run("PRAGMA user_version").first?.first?.integer ?? 0
            guard done <= schema.count else {
                throw DatabaseError(description: "the file was written by a newer version of the app")
            }
            for step in schema.dropFirst(done) { try database.run(step) }
            if done < schema.count { try database.run("PRAGMA user_version = \(schema.count)") }
        }
        opened = database
        return database
    }
}
