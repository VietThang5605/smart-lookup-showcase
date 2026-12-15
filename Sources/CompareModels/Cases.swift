import Foundation
import LookupCore

/// One sentence to explain. All sentences were made up for this comparison, so nothing in them is private.
struct Case {
    enum Kind: String { case word, phrasalVerb = "phrasal verb", idiom, collocation, sense = "several senses", scan = "scanned page", match = "sense matching" }

    let kind: Kind
    let selection: String
    let sentence: String
    /// The **Expression** a good answer names.
    let expression: String
    /// A saved entry to match against, and whether it is the same **Sense**.
    var saved: (meaning: Meaning, isSame: Bool)?

    init(_ kind: Kind, _ selection: String, _ sentence: String, _ expression: String, saved: (meaning: Meaning, isSame: Bool)? = nil) {
        self.kind = kind
        self.selection = selection
        self.sentence = sentence
        self.expression = expression
        self.saved = saved
    }

    private static let riverBank = Meaning(expression: "bank", partOfSpeech: "noun", ipa: "bæŋk", explanation: "The land along the side of a river.")
    private static let brightLight = Meaning(expression: "bright", partOfSpeech: "adjective", ipa: "braɪt", explanation: "Full of light.")
    private static let runOutOf = Meaning(expression: "run out of", partOfSpeech: "phrasal verb", ipa: "rʌn aʊt əv", explanation: "To use all of something so that none is left.")

    static let all = [
        Case(.phrasalVerb, "put", "She put up with the noise for years.", "put up with"),
        Case(.phrasalVerb, "ran", "We ran out of milk on Sunday morning.", "run out of"),
        Case(.phrasalVerb, "turned", "He turned down the job because the pay was too low.", "turn down"),
        Case(.phrasalVerb, "figure", "It took me an hour to figure out how the lock worked.", "figure out"),
        Case(.word, "resilient", "The new network is more resilient than the old one.", "resilient"),
        Case(.word, "reluctant", "Many farmers were reluctant to change their methods.", "reluctant"),
        Case(.word, "undermine", "Constant criticism can undermine a child's confidence.", "undermine"),
        Case(.word, "subtle", "There is a subtle difference between the two colours.", "subtle"),
        Case(.idiom, "blue moon", "My brother only visits us once in a blue moon.", "once in a blue moon"),
        Case(.idiom, "bank", "14. Break the bank", "break the bank"),
        Case(.idiom, "ice", "Her joke broke the ice, and everyone began to talk.", "break the ice"),
        Case(.collocation, "toll", "Years of night work took a toll on his health.", "take a toll on"),
        Case(.collocation, "heavy", "Expect heavy traffic on the bridge this evening.", "heavy traffic"),
        Case(.collocation, "draw", "It is too early to draw a conclusion from one test.", "draw a conclusion"),
        Case(.sense, "bank", "They sat on the bank and watched the boats go by.", "bank"),
        Case(.sense, "address", "The report fails to address the main cause of the problem.", "address"),
        Case(.sense, "issue", "The article appeared in the March issue of the magazine.", "issue"),
        Case(.sense, "fine", "He had to pay a fine for parking on the corner.", "fine"),
        Case(.scan, "with drew", "The com mittee with drew its sup port after the sec ond vote.", "withdraw"),
        Case(.scan, "thres hold", "Pain begins when the pres sure pas ses a cer tain thres hold.", "threshold"),
        Case(.match, "bank", "The path follows the left bank as far as the mill.", "bank", saved: (riverBank, true)),
        Case(.match, "bank", "The bank refused to lend her the money.", "bank", saved: (riverBank, false)),
        Case(.match, "bright", "The kitchen is bright and warm in the morning.", "bright", saved: (brightLight, true)),
        Case(.match, "bright", "She was a bright student who learned quickly.", "bright", saved: (brightLight, false)),
        Case(.match, "run", "Call me before you run out of money.", "run out of", saved: (runOutOf, true)),
        Case(.match, "run", "The dog likes to run along the beach.", "run", saved: (runOutOf, false)),
    ]

    func question(entry: VocabularyEntry.ID) -> Question {
        let range = sentence.range(of: selection)!
        let start = sentence.distance(from: sentence.startIndex, to: range.lowerBound)
        return Question(
            selection: selection, context: sentence, selectionInContext: start..<start + selection.count,
            savedSenses: saved.map { [SavedSense(entry: entry, meaning: $0.meaning)] } ?? []
        )
    }
}
