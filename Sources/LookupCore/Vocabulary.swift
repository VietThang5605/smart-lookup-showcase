import Foundation
import Observation

/// Where **Vocabulary Entries** are kept on this Mac.
@MainActor
public protocol VocabularyStore {
    /// Every entry, oldest first.
    func entries() throws -> [VocabularyEntry]
    func addEntry(_ meaning: Meaning, created: Date, encounter: Encounter?) throws
    func addEncounter(_ encounter: Encounter, to entry: VocabularyEntry.ID) throws
    /// Takes the encounter out of its entry and starts a new entry with it, or does neither.
    func moveEncounter(
        _ encounter: Encounter, from entry: VocabularyEntry.ID, toNewEntry meaning: Meaning, created: Date
    ) throws
}

/// How a **Lookup** relates to the vocabulary. `sentences` counts the entry's **Encounters**.
public enum SaveStatus: Sendable, Equatable {
    case notSaved
    /// Not saved, but looked up so often that the learner may want to.
    case worthSaving(lookups: Int)
    /// The **Sense** is saved, but not from this sentence.
    case matched(sentences: Int)
    case saved(sentences: Int)
}

/// What saving a **Lookup** did.
public enum SaveResult: Sendable, Equatable {
    case newEntry
    /// Added to the entry with the same **Sense**.
    case addedSentence(entry: VocabularyEntry.ID, sentences: Int)
    case alreadySaved(sentences: Int)
}

/// One **Expression** in one **Sense** that the learner chose to keep.
public struct VocabularyEntry: Sendable, Equatable, Identifiable {
    public var id: Int
    public var meaning: Meaning
    public var created: Date
    /// Oldest first. Empty when the entry was saved from a **Lookup** without context.
    public var encounters: [Encounter]

    public init(id: Int, meaning: Meaning, created: Date, encounters: [Encounter]) {
        self.id = id
        self.meaning = meaning
        self.created = created
        self.encounters = encounters
    }
}

/// One sentence saved under a **Vocabulary Entry**. It is a copy, so it does not depend on **Lookup History**.
public struct Encounter: Sendable, Equatable {
    public var sentence: String
    public var selection: String
    /// Where the selection starts in `sentence`, in characters. Nil when unknown.
    public var selectionStart: Int?
    public var context: String?
    public var sourceApp: SourceApp
    public var date: Date

    public init(
        sentence: String, selection: String, selectionStart: Int?, context: String?, sourceApp: SourceApp, date: Date
    ) {
        self.sentence = sentence
        self.selection = selection
        self.selectionStart = selectionStart
        self.context = context
        self.sourceApp = sourceApp
        self.date = date
    }
}

/// The **Vocabulary Entries** the learner chose to keep.
@MainActor @Observable
public final class Vocabulary {
    public enum Order: Sendable {
        case newestFirst, oldestFirst
    }

    /// Goes up when the vocabulary changes, so that an open window can reload.
    public private(set) var changes = 0

    @ObservationIgnored private let store: any VocabularyStore
    @ObservationIgnored private let explainer: any Explainer
    @ObservationIgnored private let now: () -> Date

    /// `explainer` matches older lookups again before they are saved.
    public init(store: any VocabularyStore, explainer: any Explainer, now: @escaping () -> Date = Date.init) {
        self.store = store
        self.explainer = explainer
        self.now = now
    }

    /// Lookups of one unsaved **Expression** before the learner is asked whether to save it.
    private static let lookupsWorthSaving = 3

    /// What to show before the learner saves anything.
    public func status(of lookup: Lookup) throws -> SaveStatus {
        try statuses(of: [lookup])[0]
    }

    /// As `status(of:)` for many lookups, reading the vocabulary once.
    public func statuses(of lookups: [Lookup]) throws -> [SaveStatus] {
        let entries = try store.entries()
        return lookups.map { lookup in
            guard case .explained(let meaning) = lookup.answer else { return .notSaved }
            if let holder = entries.holding(lookup, meaning) { return .saved(sentences: holder.encounters.count) }
            if let matched = entries.first(where: { $0.id == lookup.matchedEntry }) {
                return matched.hasAlready(lookup)
                    ? .saved(sentences: matched.encounters.count) : .matched(sentences: matched.encounters.count)
            }
            let isKnown = entries.contains { $0.meaning.isSameExpression(as: meaning) }
            return isKnown || lookup.timesLookedUp < Self.lookupsWorthSaving ? .notSaved : .worthSaving(lookups: lookup.timesLookedUp)
        }
    }

    /// Adds the sentence to the entry with the same **Sense**, or creates an entry when there is none.
    /// Nil when there is no **Explanation** to save. Throws `ExplanationFailure`, having saved nothing,
    /// when the senses saved since the lookup could not be compared.
    @discardableResult
    public func save(_ lookup: Lookup) async throws -> SaveResult? {
        guard case .explained(let meaning) = lookup.answer else { return nil }
        if let holder = try store.entries().holding(lookup, meaning) { return .alreadySaved(sentences: holder.encounters.count) }

        let matchedEntry = try await currentMatch(of: lookup)
        // Another save may have finished during the request.
        if let holder = try store.entries().holding(lookup, meaning) { return .alreadySaved(sentences: holder.encounters.count) }

        let date = now(), encounter = lookup.encounter(on: lookup.date ?? date)
        guard let matched = try entry(matchedEntry) else {
            try store.addEntry(meaning, created: date, encounter: encounter)
            changes += 1
            return .newEntry
        }
        guard let encounter, !matched.hasAlready(lookup) else {
            return .alreadySaved(sentences: matched.encounters.count)
        }
        try store.addEncounter(encounter, to: matched.id)
        changes += 1
        return .addedSentence(entry: matched.id, sentences: matched.encounters.count + 1)
    }

    /// "Different meaning": moves the lookup's sentence out of `entry`, which `save` added it to,
    /// into an entry of its own. Does nothing when it is no longer there.
    public func separate(_ lookup: Lookup, from entry: VocabularyEntry.ID) throws {
        guard case .explained(let meaning) = lookup.answer,
              let encounter = try self.entry(entry)?.encounters.first(where: { $0.sentence == lookup.sentence }) else { return }
        try store.moveEncounter(encounter, from: entry, toNewEntry: meaning, created: now())
        changes += 1
    }

    /// The saved senses that this lookup may be, likeliest first.
    func savedSenses(for lookup: Lookup) throws -> [SavedSense] {
        try Candidates(for: lookup).choose(from: store.entries()).map { SavedSense(entry: $0.id, meaning: $0.meaning) }
    }

    /// The match found by the lookup, or a new one when the senses it was compared with have changed.
    private func currentMatch(of lookup: Lookup) async throws -> VocabularyEntry.ID? {
        var matchedEntry = lookup.matchedEntry, comparedWith = lookup.comparedWith
        // Asks again if another save changed the senses during the request.
        while true {
            let savedSenses = try savedSenses(for: lookup)
            if savedSenses.fingerprint == comparedWith { return matchedEntry }
            if savedSenses.isEmpty { return nil }
            var latest: Reply?
            for try await reply in explainer.explain(lookup.question(savedSenses: savedSenses)) { latest = reply }
            guard let latest else { throw ExplanationFailure.unreadableAnswer }
            matchedEntry = latest.matchedEntry
            comparedWith = savedSenses.fingerprint
        }
    }

    private func entry(_ id: VocabularyEntry.ID?) throws -> VocabularyEntry? {
        guard let id else { return nil }
        return try store.entries().first { $0.id == id }
    }

    /// The entries whose expression, explanation or sentences contain `text`, sorted by date saved.
    public func entries(searching text: String = "", order: Order = .newestFirst) throws -> [VocabularyEntry] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let found = try store.entries().filter { entry in
            text.isEmpty || ([entry.meaning.expression, entry.meaning.explanation] + entry.encounters.map(\.sentence))
                .contains { $0.localizedStandardContains(text) }
        }
        // Entries with the same date stay in the order they were saved.
        let oldestFirst = found.sorted { ($0.created, $0.id) < ($1.created, $1.id) }
        return order == .oldestFirst ? oldestFirst : oldestFirst.reversed()
    }
}

private extension Meaning {
    func isSameExpression(as other: Meaning) -> Bool {
        expression.caseInsensitiveCompare(other.expression) == .orderedSame
    }
}

private extension [VocabularyEntry] {
    /// The entry this very lookup was saved in. When that is unclear there is none, because an
    /// extra entry can be deleted but a wrong "Saved" keeps a new **Sense** out.
    func holding(_ lookup: Lookup, _ meaning: Meaning) -> VocabularyEntry? {
        first { entry in
            guard let sentence = lookup.sentence else {
                return entry.encounters.isEmpty && entry.meaning.isSameExpression(as: meaning)
            }
            return entry.encounters.contains { encounter in
                guard encounter.sentence == sentence,
                      lookup.sentenceStandsAlone || encounter.context == lookup.context else { return false }
                guard let saved = encounter.selectionStart, let current = lookup.selectionStart else {
                    // Which occurrence was selected is unknown. Only the very same answer is surely the same.
                    return entry.meaning == meaning
                }
                // The entry may word its expression differently when the sentence was added to a match.
                if saved == current { return encounter.selection == lookup.selection || entry.meaning.isSameExpression(as: meaning) }
                // Another part of one expression, such as "up" in "put up with", is the same place;
                // the same word elsewhere in the sentence, such as "booked" and "book", is not.
                return meaning.expression.contains(" ") && entry.meaning.isSameExpression(as: meaning)
                    && encounter.selection.caseInsensitiveCompare(lookup.selection) != .orderedSame
            }
        }
    }
}

private extension VocabularyEntry {
    /// Whether saving the lookup here would add nothing.
    func hasAlready(_ lookup: Lookup) -> Bool {
        guard let sentence = lookup.sentence else { return true }
        return encounters.contains { $0.sentence == sentence }
    }
}

private extension Lookup {
    func encounter(on date: Date) -> Encounter? {
        sentence.map {
            Encounter(
                sentence: $0, selection: selection, selectionStart: selectionStart,
                context: context, sourceApp: sourceApp, date: date
            )
        }
    }
}
