import CoreGraphics
import Foundation
import os

/// One **Lookup** as the popup shows it.
public struct Lookup: Sendable, Equatable {
    public var selection: String
    /// The sentence containing the selection. Nil when no context was found.
    public var sentence: String?
    /// Where the selection starts in `sentence`, in characters. Nil when unknown, because the
    /// selected text occurs there more than once and the app did not say which one was selected.
    public var selectionStart: Int?
    /// The sentence plus one on each side, capped at about 1,000 characters.
    public var context: String?
    /// Where the selection is in `context`, in characters.
    public var selectionInContext: Range<Int>?
    public var selectionBounds: CGRect?
    public var sourceApp: SourceApp
    /// How easy its **Explanation** and **Illustration** have to be.
    public var level: Level
    public var answer: Answer = .loading
    /// When it was explained. Nil until then.
    public var date: Date?
    /// The entry whose **Sense** this is, as the provider chose when it answered.
    public var matchedEntry: VocabularyEntry.ID?
    /// Identifies the saved senses the provider chose from. Nil when there were none.
    public var comparedWith: String?
    /// How often its **Expression** has been looked up, this time included. Known only right
    /// after it is explained, and zero otherwise.
    public var timesLookedUp = 0
    /// The **Illustration** and **Translation**, as far as the learner has opened them.
    public var aids: [Aid: AidAnswer] = [:]
    /// Where it was recorded in the **Lookup History**. Nil until it is explained.
    var recorded: StoredLookup.ID?

    func question(savedSenses: [SavedSense]) -> Question {
        Question(selection: selection, context: context, selectionInContext: selectionInContext, savedSenses: savedSenses, level: level)
    }
}

public enum LookupOutcome: Sendable, Equatable {
    case found(Lookup)
    case nothingSelected
    /// The selection is longer than a short phrase.
    case selectionTooLong
    case secureInput
    case excludedApp(SourceApp)
    case accessibilityNotGranted
}

/// What is known so far about the meaning of a **Lookup**.
public enum Answer: Sendable, Equatable {
    case loading
    /// Still arriving; some fields may be incomplete.
    case partial(Meaning)
    case explained(Meaning)
    case failed(ExplanationFailure)
}

@MainActor
public final class LookupEngine {
    /// Longer selections are not a word or short phrase.
    public static let maximumSelectionWords = 8
    /// Catches long text without spaces, such as a token or minified code, which counts as one word.
    public static let maximumSelectionCharacters = 200

    private let capture: any SelectionCapturing
    private let explainer: any Explainer
    private let history: LookupHistory
    private let vocabulary: Vocabulary
    private let preferences: Preferences
    private let now: () -> Date
    /// The newest lookup. An older one is cancelled before this is replaced.
    private var current: Task<Void, Never>?
    /// The tabs of the current lookup that are being filled.
    private var helping: [Aid: Task<Void, Never>] = [:]

    private static let log = Logger(subsystem: "local.smartlookup.app", category: "storage")

    public init(
        capture: any SelectionCapturing, explainer: any Explainer, history: LookupHistory,
        vocabulary: Vocabulary, preferences: Preferences, now: @escaping () -> Date = Date.init
    ) {
        self.capture = capture
        self.explainer = explainer
        self.history = history
        self.vocabulary = vocabulary
        self.preferences = preferences
        self.now = now
    }

    /// Reads the selection and explains it, from **Lookup History** when the same selection was
    /// explained in the same sentence before, reporting each change to show. Replaces any earlier
    /// lookup that is still running: nothing more is reported for that one.
    public func lookUp(onUpdate: @escaping @MainActor (LookupOutcome) -> Void) async {
        await replaceCurrent { [self] in
            let outcome = outcome(of: await capture.captureSelection(excluding: preferences.excludedApps))
            if case .found(let lookup) = outcome, let earlier = earlierLookup(like: lookup) {
                return complete(lookup, with: earlier, onUpdate: onUpdate)
            }
            report(outcome, to: onUpdate)
            if case .found(let lookup) = outcome { await explain(lookup, onUpdate: onUpdate) }
        }
    }

    /// Stops the current lookup and its tabs. Nothing more is reported for them.
    public func cancel() {
        current?.cancel()
        current = nil
        helping.values.forEach { $0.cancel() }
        helping = [:]
    }

    /// Asks for an **Illustration** or **Translation** the first time its tab is opened, and stores
    /// it with the lookup. Does nothing when the tab has an answer or a failure already or is being
    /// filled, or when there is no **Explanation** yet.
    public func open(_ aid: Aid, of lookup: Lookup, onUpdate: @escaping @MainActor (AidAnswer) -> Void) async {
        switch lookup.aids[aid] {
        case .ready, .failed: return
        // Unfinished, and stopped when the popup closed, unless it is still being filled.
        case nil, .loading, .partial: if helping[aid] != nil { return }
        }
        await ask(for: aid, of: lookup, onUpdate: onUpdate)
    }

    /// Asks again after a failure.
    public func retry(_ aid: Aid, of lookup: Lookup, onUpdate: @escaping @MainActor (AidAnswer) -> Void) async {
        guard case .failed = lookup.aids[aid] else { return }
        await ask(for: aid, of: lookup, onUpdate: onUpdate)
    }

    private func ask(for aid: Aid, of lookup: Lookup, onUpdate: @escaping @MainActor (AidAnswer) -> Void) async {
        guard case .explained(let meaning) = lookup.answer else { return }
        let question = AidQuestion(
            aid: aid, meaning: meaning, context: lookup.context, selectionInContext: lookup.selectionInContext,
            level: lookup.level
        )
        helping[aid]?.cancel()
        let task = Task {
            @MainActor func show(_ answer: AidAnswer) {
                if !Task.isCancelled { onUpdate(answer) }
            }
            show(.loading)
            do {
                var latest: String?
                for try await text in explainer.help(question) {
                    latest = text
                    show(.partial(text))
                }
                guard !Task.isCancelled else { return }
                guard let latest else { return show(.failed(.unreadableAnswer)) }
                if let id = lookup.recorded { _ = loggingFailures { try history.keep(latest, as: aid, with: id) } }
                show(.ready(latest))
            } catch {
                show(.failed(error as? ExplanationFailure ?? .serviceError))
            }
        }
        helping[aid] = task
        await task.value
        if !task.isCancelled { helping[aid] = nil }
    }

    /// Asks again about a lookup that failed, without reading the selection again.
    public func retry(_ lookup: Lookup, onUpdate: @escaping @MainActor (LookupOutcome) -> Void) async {
        await replaceCurrent { [self] in
            var lookup = lookup
            lookup.answer = .loading
            report(.found(lookup), to: onUpdate)
            await explain(lookup, onUpdate: onUpdate)
        }
    }

    private func replaceCurrent(with work: @escaping @MainActor () async -> Void) async {
        cancel()
        let task = Task { await work() }
        current = task
        await task.value
    }

    /// Cancelling and reporting both happen on the main actor, so a cancelled lookup can never
    /// report after the one that replaced it.
    private func report(_ outcome: LookupOutcome, to onUpdate: @MainActor (LookupOutcome) -> Void) {
        if !Task.isCancelled { onUpdate(outcome) }
    }

    private func explain(_ lookup: Lookup, onUpdate: @MainActor (LookupOutcome) -> Void) async {
        // A lookup cancelled while the selection was being read must not send anything.
        guard !Task.isCancelled else { return }
        func show(_ answer: Answer) {
            var lookup = lookup
            lookup.answer = answer
            report(.found(lookup), to: onUpdate)
        }
        let savedSenses = loggingFailures { try vocabulary.savedSenses(for: lookup) } ?? []
        var latest: Reply?
        do {
            for try await reply in explainer.explain(lookup.question(savedSenses: savedSenses)) {
                if reply.meaning != latest?.meaning { show(.partial(reply.meaning)) }
                latest = reply
            }
            guard let latest else { return show(.failed(.unreadableAnswer)) }
            var lookup = lookup
            lookup.matchedEntry = latest.matchedEntry
            lookup.comparedWith = savedSenses.fingerprint
            complete(lookup, with: latest.meaning, onUpdate: onUpdate)
        } catch {
            show(.failed(error as? ExplanationFailure ?? .serviceError))
        }
    }

    /// Shows the answer of an earlier lookup, with what was known then about saved senses.
    private func complete(_ lookup: Lookup, with earlier: LookupRecord, onUpdate: @MainActor (LookupOutcome) -> Void) {
        var lookup = lookup
        lookup.matchedEntry = earlier.matchedEntry
        lookup.comparedWith = earlier.comparedWith
        lookup.aids = earlier.aids.mapValues(AidAnswer.ready)
        complete(lookup, with: earlier.meaning, onUpdate: onUpdate)
    }

    /// Records the lookup and shows its answer. One that was replaced or closed is not recorded.
    private func complete(_ lookup: Lookup, with meaning: Meaning, onUpdate: @MainActor (LookupOutcome) -> Void) {
        guard !Task.isCancelled else { return }
        var lookup = lookup
        let date = now()
        lookup.answer = .explained(meaning)
        lookup.date = date
        let recorded = loggingFailures {
            let id = try history.add(LookupRecord(
                selection: lookup.selection, selectionStart: lookup.selectionStart, sentence: lookup.sentence,
                context: lookup.context, selectionInContext: lookup.selectionInContext, sourceApp: lookup.sourceApp, level: lookup.level, meaning: meaning,
                matchedEntry: lookup.matchedEntry, comparedWith: lookup.comparedWith,
                aids: lookup.aids.compactMapValues { if case .ready(let text) = $0 { text } else { nil } }, date: date
            ))
            return (id: id, times: try history.numberOfLookups(of: meaning.expression))
        }
        lookup.recorded = recorded?.id
        lookup.timesLookedUp = recorded?.times ?? 0
        report(.found(lookup), to: onUpdate)
    }

    private func earlierLookup(like lookup: Lookup) -> LookupRecord? {
        guard let key = lookup.reuseKey else { return nil }
        return loggingFailures { try history.latest(matching: key) } ?? nil
    }

    /// A lookup works without its history and vocabulary, so a storage problem is logged, not shown.
    private func loggingFailures<Result>(_ work: () throws -> Result) -> Result? {
        do {
            return try work()
        } catch {
            Self.log.error("Storage failed during a lookup: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    private func outcome(of result: CaptureResult) -> LookupOutcome {
        switch result {
        case .nothingSelected: return .nothingSelected
        case .secureInput: return .secureInput
        case .excludedApp(let app): return .excludedApp(app)
        case .accessibilityNotGranted: return .accessibilityNotGranted
        case .captured(let captured):
            let selection = SentenceContext.collapsingWhitespace(captured.selection)
            if selection.isEmpty { return .nothingSelected }
            if selection.split(separator: " ").count > Self.maximumSelectionWords
                || selection.count > Self.maximumSelectionCharacters { return .selectionTooLong }
            let found = captured.passage.flatMap { SentenceContext($0, selection: captured.selection) }
            return .found(Lookup(
                selection: selection,
                sentence: found?.sentence,
                selectionStart: found?.selectionStart,
                context: found?.context,
                selectionInContext: found?.selectionInContext,
                selectionBounds: captured.selectionBounds,
                sourceApp: captured.sourceApp,
                level: preferences.level
            ))
        }
    }
}
