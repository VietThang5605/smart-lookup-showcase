import CryptoKit
import Foundation
import NaturalLanguage

/// Finds the **Vocabulary Entries** whose **Sense** a lookup may be, by shared words. Only the
/// provider can tell whether the sense is the same.
struct Candidates {
    /// How many are offered to the provider at most.
    static let limit = 10

    private let selected: Set<String>
    /// The selected words that say something about the expression, or all when none do.
    private let telling: Set<String>
    private let sentence: Set<String>

    init(for lookup: Lookup) {
        selected = lookup.selectionStart.flatMap { start in
            lookup.sentence.map { Self.words(of: $0, in: start..<(start + lookup.selection.count)) }
        } ?? Self.words(of: lookup.selection)
        // "up" finds "put up with", but "put up" should not find everything with "up".
        let uncommon = selected.subtracting(Self.commonWords)
        telling = uncommon.isEmpty ? selected : uncommon
        sentence = lookup.sentence.map { Self.words(of: $0) } ?? selected
    }

    /// Entries sharing a telling word with the selection, or any word when the sentence has the whole
    /// expression. Those found whole come first, then those sharing most words, then the newest.
    func choose(from entries: [VocabularyEntry]) -> [VocabularyEntry] {
        struct Found {
            var entry: VocabularyEntry
            var isWhole: Bool
            var shared: Int
        }
        let found = entries.compactMap { entry -> Found? in
            // Saved expressions are in base form already.
            let words = Self.plainWords(of: entry.meaning.expression)
            let shared = words.intersection(selected).count
            let isWhole = words.subtracting(Self.placeholders).isSubset(of: sentence)
            guard !words.isDisjoint(with: telling) || (isWhole && shared > 0) else { return nil }
            return Found(entry: entry, isWhole: isWhole, shared: shared)
        }
        return found.sorted { a, b in
            (a.isWhole ? 1 : 0, a.shared, a.entry.id) > (b.isWhole ? 1 : 0, b.shared, b.entry.id)
        }.prefix(Self.limit).map(\.entry)
    }

    /// The words of `text` as written and in base form, in lower case: "took" gives "took" and "take".
    /// `range` limits them to those it touches, in characters, while the rest still helps find base forms.
    private static func words(of text: String, in range: Range<Int>? = nil) -> Set<String> {
        let wanted = range.flatMap { range -> Range<String.Index>? in
            guard let start = text.index(text.startIndex, offsetBy: range.lowerBound, limitedBy: text.endIndex),
                  let end = text.index(start, offsetBy: range.count, limitedBy: text.endIndex) else { return nil }
            return start..<end
        } ?? text.startIndex..<text.endIndex
        let written = plainWords(of: String(text[wanted]))
        var words = written.union(written.flatMap(IrregularForms.baseForms))
        let tagger = NLTagger(tagSchemes: [.lemma])
        tagger.string = text
        tagger.setLanguage(.english, range: text.startIndex..<text.endIndex)
        tagger.enumerateTags(in: wanted, unit: .word, scheme: .lemma, options: [.omitWhitespace, .omitPunctuation]) { tag, _ in
            if let tag { words.insert(tag.rawValue.lowercased()) }
            return true
        }
        return words
    }

    private static func plainWords(of text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "-" }.map(String.init))
    }

    /// Stand for any person or thing in an expression, such as "take someone seriously".
    private static let placeholders: Set<String> = ["someone", "something", "somebody", "someone's", "one's", "oneself"]

    /// Shared by too many expressions to mean anything beside another word.
    private static let commonWords: Set<String> = placeholders.union([
        "a", "an", "the", "to", "of", "in", "on", "at", "by", "for", "with", "from", "into", "up", "down", "out", "off",
        "over", "about", "and", "or", "not", "no", "be", "is", "are", "was", "were", "have", "has", "had", "do", "does", "did",
        "it", "its", "this", "that", "my", "your", "his", "her", "our", "their", "i", "you", "he", "she", "we", "they",
    ])
}

extension [SavedSense] {
    /// Changes when a sense is added, edited or removed. Nil when there are none. It is a hash, so
    /// that **Lookup History** holds no copy of the vocabulary.
    var fingerprint: String? {
        if isEmpty { return nil }
        let text = sorted { $0.entry < $1.entry }
            .map { "\($0.entry)\u{1F}\($0.meaning.expression)\u{1F}\($0.meaning.partOfSpeech)\u{1F}\($0.meaning.explanation)" }
            .joined(separator: "\u{1E}")
        return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
