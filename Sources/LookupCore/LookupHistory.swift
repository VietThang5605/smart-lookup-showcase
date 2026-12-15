import Foundation
import Observation

/// Where **Lookup History** is kept on this Mac.
@MainActor
public protocol LookupHistoryStore {
    func add(_ record: LookupRecord) throws -> StoredLookup.ID
    /// Adds an **Illustration** or **Translation** to a stored lookup. Does nothing when it was deleted.
    func keep(_ text: String, as aid: Aid, with lookup: StoredLookup.ID) throws
    /// Every **Lookup**, oldest first.
    func lookups() throws -> [StoredLookup]
    /// The latest **Lookup** that `key` describes.
    func latest(matching key: ReuseKey) throws -> LookupRecord?
    /// How many lookups had this **Expression**, ignoring case.
    func numberOfLookups(of expression: String) throws -> Int
    func deleteLookups(_ ids: [StoredLookup.ID]) throws
    /// Returns how many there were.
    func deleteLookups(before date: Date) throws -> Int
    func deleteAllLookups() throws
}

public struct StoredLookup: Sendable, Equatable, Identifiable {
    /// Higher for later lookups.
    public var id: Int
    public var record: LookupRecord

    public init(id: Int, record: LookupRecord) {
        self.id = id
        self.record = record
    }
}

/// The automatic record of every **Lookup**, kept for a limited time. Deleting from it never
/// touches the vocabulary.
@MainActor @Observable
public final class LookupHistory {
    public static let daysKept = 90

    /// Goes up when the history changes, so that an open window can reload.
    public private(set) var changes = 0

    @ObservationIgnored private let store: any LookupHistoryStore
    @ObservationIgnored private let now: () -> Date

    public init(store: any LookupHistoryStore, now: @escaping () -> Date = Date.init) {
        self.store = store
        self.now = now
    }

    /// Every **Expression** looked up, the latest first.
    public func groups() throws -> [HistoryGroup] {
        let latestFirst = try store.lookups().filter { $0.record.date >= oldestKept }.reversed()
        return Self.grouped(Array(latestFirst)) { $0.record.meaning.expression.lowercased() }.map { lookups in
            HistoryGroup(items: Self.grouped(lookups) { HistoryItem.Identity($0.record) }.map(HistoryItem.init))
        }
    }

    /// Deletes every repeat of this lookup, so that the next one asks the provider again.
    public func delete(_ item: HistoryItem) throws {
        try store.deleteLookups(item.lookupIDs)
        changes += 1
    }

    public func delete(_ group: HistoryGroup) throws {
        try store.deleteLookups(group.items.flatMap(\.lookupIDs))
        changes += 1
    }

    public func clear() throws {
        try store.deleteAllLookups()
        changes += 1
    }

    /// Deletes lookups older than `daysKept`.
    public func removeExpired() throws {
        if try store.deleteLookups(before: oldestKept) > 0 { changes += 1 }
    }

    private var oldestKept: Date { now().addingTimeInterval(-Double(Self.daysKept) * 86_400) }

    func add(_ record: LookupRecord) throws -> StoredLookup.ID {
        try removeExpired()
        let id = try store.add(record)
        changes += 1
        return id
    }

    func keep(_ text: String, as aid: Aid, with lookup: StoredLookup.ID) throws {
        try store.keep(text, as: aid, with: lookup)
    }

    /// The latest lookup that `key` describes and that has not expired.
    func latest(matching key: ReuseKey) throws -> LookupRecord? {
        try removeExpired()
        return try store.latest(matching: key)
    }

    func numberOfLookups(of expression: String) throws -> Int {
        try store.numberOfLookups(of: expression)
    }

    /// Groups in the order of their first element.
    private static func grouped<Element, Key: Hashable>(_ elements: [Element], by key: (Element) -> Key) -> [[Element]] {
        var places: [Key: Int] = [:], groups: [[Element]] = []
        for element in elements {
            let key = key(element)
            if let place = places[key] {
                groups[place].append(element)
            } else {
                places[key] = groups.count
                groups.append([element])
            }
        }
        return groups
    }
}

/// All lookups of one **Expression**.
public struct HistoryGroup: Sendable, Equatable, Identifiable {
    /// The latest first. Never empty.
    public let items: [HistoryItem]

    public var id: String { expression.lowercased() }
    public var latest: HistoryItem { items[0] }
    public var expression: String { latest.meaning.expression }
    public var times: Int { items.reduce(0) { $0 + $1.times } }
    public var lastDate: Date { latest.date }
}

/// One **Selection** in one place, with every time it was looked up there.
public struct HistoryItem: Sendable, Equatable, Identifiable {
    /// The first lookup, so that repeating it keeps the same item. Once deleted, a later lookup may get it.
    public let id: StoredLookup.ID
    /// The latest lookup, ready to be saved.
    public let lookup: Lookup
    public let meaning: Meaning
    public let date: Date
    /// Every app it was looked up in, the latest first.
    public let sourceApps: [SourceApp]
    fileprivate let lookupIDs: [StoredLookup.ID]

    public var times: Int { lookupIDs.count }

    /// What makes two lookups the same item: they would reuse the same answer, and have it.
    fileprivate struct Identity: Hashable {
        var key: ReuseKey?
        var sentence, context: String?
        var selection: String
        var meaning: Meaning

        init(_ record: LookupRecord) {
            key = Lookup(record).reuseKey
            (selection, meaning) = (record.selection, record.meaning)
            // Without a key the text around the selection is all there is to compare.
            if key == nil { (sentence, context) = (record.sentence, record.context) }
        }
    }

    /// `lookups` has the latest first and is not empty.
    fileprivate init(_ lookups: [StoredLookup]) {
        lookupIDs = lookups.map(\.id)
        id = lookupIDs.min()!
        lookup = Lookup(lookups[0].record)
        meaning = lookups[0].record.meaning
        date = lookups[0].record.date
        sourceApps = lookups.reduce(into: []) { apps, lookup in
            if !apps.contains(lookup.record.sourceApp) { apps.append(lookup.record.sourceApp) }
        }
    }
}

/// What must be the same for an earlier **Lookup** to answer a new one.
public struct ReuseKey: Sendable, Hashable {
    public var selection: String
    /// Nil matches only lookups that had no context.
    public var sentence: String?
    /// Where the selection starts in `sentence`, in characters.
    public var selectionStart: Int?
    /// Nil when the sentence is enough and the text around it may differ.
    public var context: String?
    public var level: Level
}

extension Lookup {
    /// Shorter sentences are mostly headings, table cells and list items, where the text around
    /// them settles the **Sense**, such as "Bank" between "River" and "Flood plain".
    private static let wordsThatStandAlone = 5

    /// False when the same sentence elsewhere may have another **Sense**.
    var sentenceStandsAlone: Bool {
        (sentence ?? "").split(separator: " ").count >= Self.wordsThatStandAlone
    }

    /// A completed lookup as it was when it was recorded.
    init(_ record: LookupRecord) {
        self.init(
            selection: record.selection, sentence: record.sentence, selectionStart: record.selectionStart, context: record.context,
            selectionInContext: record.selectionInContext, sourceApp: record.sourceApp, level: record.level, answer: .explained(record.meaning),
            date: record.date, matchedEntry: record.matchedEntry, comparedWith: record.comparedWith
        )
    }

    /// Nil when it is not known which occurrence in the sentence was selected.
    var reuseKey: ReuseKey? {
        guard let sentence else { return ReuseKey(selection: selection, level: level) }
        guard let selectionStart else { return nil }
        return ReuseKey(
            selection: selection, sentence: sentence, selectionStart: selectionStart, context: sentenceStandsAlone ? nil : context,
            level: level
        )
    }
}

/// One completed **Lookup** in the **Lookup History**.
public struct LookupRecord: Sendable, Equatable {
    public var selection: String
    /// Where the selection starts in `sentence`, in characters. Nil when unknown.
    public var selectionStart: Int?
    /// Nil when no context was found.
    public var sentence: String?
    public var context: String?
    /// Where the selection is in `context`, in characters.
    public var selectionInContext: Range<Int>?
    public var sourceApp: SourceApp
    public var level: Level
    public var meaning: Meaning
    public var matchedEntry: VocabularyEntry.ID?
    public var comparedWith: String?
    /// The **Illustration** and **Translation**, if the learner opened them.
    public var aids: [Aid: String]
    public var date: Date

    public init(
        selection: String, selectionStart: Int?, sentence: String?, context: String?, selectionInContext: Range<Int>?,
        sourceApp: SourceApp, level: Level, meaning: Meaning, matchedEntry: VocabularyEntry.ID?, comparedWith: String?,
        aids: [Aid: String] = [:], date: Date
    ) {
        self.selection = selection
        self.selectionStart = selectionStart
        self.sentence = sentence
        self.context = context
        self.selectionInContext = selectionInContext
        self.sourceApp = sourceApp
        self.level = level
        self.meaning = meaning
        self.matchedEntry = matchedEntry
        self.comparedWith = comparedWith
        self.aids = aids
        self.date = date
    }
}
