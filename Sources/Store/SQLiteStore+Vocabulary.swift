import Foundation
import LookupCore

extension SQLiteStore: VocabularyStore {
    public func entries() throws -> [VocabularyEntry] {
        let database = try database()
        var encounters: [Int: [Encounter]] = [:]
        for row in try database.run("""
            SELECT entry_id, sentence, selection, selection_start, context, app_name, app_bundle_id, encountered_at
            FROM encounters ORDER BY id
            """) {
            encounters[row[0].integer ?? 0, default: []].append(Encounter(
                sentence: row[1].text ?? "", selection: row[2].text ?? "", selectionStart: row[3].integer,
                context: row[4].text,
                sourceApp: SourceApp(name: row[5].text ?? "", bundleID: row[6].text),
                date: Date(timeIntervalSince1970: row[7].real ?? 0)
            ))
        }
        return try database.run("""
            SELECT id, expression, part_of_speech, ipa, explanation, created_at
            FROM vocabulary_entries ORDER BY id
            """).map { row in
            let id = row[0].integer ?? 0
            return VocabularyEntry(
                id: id,
                meaning: Meaning(
                    expression: row[1].text ?? "", partOfSpeech: row[2].text ?? "",
                    ipa: row[3].text ?? "", explanation: row[4].text ?? ""
                ),
                created: Date(timeIntervalSince1970: row[5].real ?? 0),
                encounters: encounters[id] ?? []
            )
        }
    }

    public func addEntry(_ meaning: Meaning, created: Date, encounter: Encounter?) throws {
        let database = try database()
        try database.transaction { try insert(meaning, created: created, encounter: encounter, in: database) }
    }

    public func addEncounter(_ encounter: Encounter, to entry: VocabularyEntry.ID) throws {
        try insert(encounter, entry: entry, in: database())
    }

    public func moveEncounter(
        _ encounter: Encounter, from entry: VocabularyEntry.ID, toNewEntry meaning: Meaning, created: Date
    ) throws {
        let database = try database()
        try database.transaction {
            try database.run(
                "DELETE FROM encounters WHERE entry_id = ? AND sentence = ?", [.integer(entry), .text(encounter.sentence)]
            )
            try insert(meaning, created: created, encounter: encounter, in: database)
        }
    }

    private func insert(_ meaning: Meaning, created: Date, encounter: Encounter?, in database: Database) throws {
        try database.run("""
            INSERT INTO vocabulary_entries (expression, part_of_speech, ipa, explanation, created_at)
            VALUES (?, ?, ?, ?, ?)
            """, [
                .text(meaning.expression), .text(meaning.partOfSpeech), .text(meaning.ipa),
                .text(meaning.explanation), .real(created.timeIntervalSince1970),
            ])
        guard let encounter, let entry = try database.run("SELECT last_insert_rowid()").first?.first?.integer else { return }
        try insert(encounter, entry: entry, in: database)
    }

    private func insert(_ encounter: Encounter, entry: VocabularyEntry.ID, in database: Database) throws {
        try database.run("""
            INSERT INTO encounters
            (entry_id, sentence, selection, selection_start, context, app_name, app_bundle_id, encountered_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            """, [
                .integer(entry), .text(encounter.sentence), .text(encounter.selection), Value(encounter.selectionStart),
                Value(encounter.context), .text(encounter.sourceApp.name), Value(encounter.sourceApp.bundleID),
                .real(encounter.date.timeIntervalSince1970),
            ])
    }
}
