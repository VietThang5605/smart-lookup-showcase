/// The external edge that asks an AI provider what an **Expression** means.
public protocol Explainer: Sendable {
    /// Yields the answer as it grows, and finishes only after yielding the complete one.
    /// Throws `ExplanationFailure`. Ending the iteration cancels the request.
    func explain(_ question: Question) -> AsyncThrowingStream<Reply, any Error>
    /// As `explain`, for further help with an **Expression** that has been explained.
    func help(_ question: AidQuestion) -> AsyncThrowingStream<String, any Error>
}

/// Help beyond the **Explanation**, asked for only when the learner opens its tab.
public enum Aid: Sendable, Hashable, CaseIterable {
    case illustration
    case translation
}

/// Everything a provider may be told when it is asked for an `Aid`.
public struct AidQuestion: Sendable, Equatable {
    public var aid: Aid
    public var meaning: Meaning
    public var context: String?
    /// Where the selection is in `context`, in characters.
    public var selectionInContext: Range<Int>?
    public var level: Level
}

/// What one of the tabs beside Meaning shows.
public enum AidAnswer: Sendable, Equatable {
    case loading
    /// Still arriving.
    case partial(String)
    case ready(String)
    case failed(ExplanationFailure)
}

/// Everything a provider may be told about a **Lookup**.
public struct Question: Sendable, Equatable {
    public var selection: String
    /// Nil when the most common **Sense** is wanted because there is no context.
    public var context: String?
    /// Where the selection is in `context`, in characters, so that a repeated word is not ambiguous.
    public var selectionInContext: Range<Int>?
    /// Saved **Senses** this one may be, likeliest first, for the provider to choose from.
    public var savedSenses: [SavedSense]
    public var level: Level

    public init(
        selection: String, context: String? = nil, selectionInContext: Range<Int>? = nil, savedSenses: [SavedSense] = [],
        level: Level = .b1
    ) {
        self.selection = selection
        self.context = context
        self.selectionInContext = selectionInContext
        self.savedSenses = savedSenses
        self.level = level
    }
}

/// What a provider is told about a **Vocabulary Entry**: never its sentences or source apps.
public struct SavedSense: Sendable, Equatable {
    public var entry: VocabularyEntry.ID
    public var meaning: Meaning

    public init(entry: VocabularyEntry.ID, meaning: Meaning) {
        self.entry = entry
        self.meaning = meaning
    }
}

/// An answer, or the part of it that has arrived.
public struct Reply: Sendable, Equatable {
    public var meaning: Meaning
    /// The saved **Sense** that this is, if any. Known only when the answer is complete.
    public var matchedEntry: VocabularyEntry.ID?

    public init(meaning: Meaning, matchedEntry: VocabularyEntry.ID? = nil) {
        self.meaning = meaning
        self.matchedEntry = matchedEntry
    }
}

/// What the Meaning tab shows. Fields are empty until they arrive.
public struct Meaning: Sendable, Hashable {
    /// The **Expression** in base form.
    public var expression: String
    public var partOfSpeech: String
    /// Without surrounding slashes.
    public var ipa: String
    public var explanation: String

    public init(expression: String, partOfSpeech: String, ipa: String, explanation: String) {
        self.expression = expression
        self.partOfSpeech = partOfSpeech
        self.ipa = ipa
        self.explanation = explanation
    }
}

/// Why there is no **Explanation**.
public enum ExplanationFailure: Error, Sendable, Equatable {
    case missingKey
    /// The key is stored but could not be read.
    case keyUnavailable
    case invalidKey
    case outOfCredit
    case rateLimited
    case modelUnavailable
    case refused
    case unreachable
    case timedOut
    case serviceError
    /// The answer was malformed or incomplete.
    case unreadableAnswer
}
