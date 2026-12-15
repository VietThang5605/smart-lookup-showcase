import Foundation
import NaturalLanguage

/// The sentence containing a selection, and its **Context**, found in a passage.
struct SentenceContext {
    /// The sentence containing the selection, capped at `limit` characters.
    var sentence: String
    /// The sentence plus one on each side, capped at `limit` characters.
    var context: String
    /// Where the selection is in `context`, in characters.
    var selectionInContext: Range<Int>
    /// Where the selection starts in `sentence`, in characters. Nil when the selected text occurs
    /// there more than once and the app did not say which one was selected.
    var selectionStart: Int?
    /// Whether the passage has a sentence on each side.
    var isSurrounded: Bool

    /// About how long the context may be, in characters.
    static let limit = 1_000

    init?(_ passage: Passage, selection: String) {
        let text = Self.unwrapped(passage.text, passage.lineBreaks)
        guard let selected = Self.locate(selection, in: text, near: passage.selectionOffset) else { return nil }
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        let sentences = tokenizer.tokens(for: text.startIndex..<text.endIndex).map { NSRange($0, in: text) }
        let containing = sentences.indices.filter {
            sentences[$0].location < NSMaxRange(selected) && NSMaxRange(sentences[$0]) > selected.location
        }
        guard let first = containing.first, let last = containing.last else { return nil }
        let ns = text as NSString
        func span(_ from: Int, _ to: Int) -> NSRange {
            NSRange(location: sentences[from].location, length: NSMaxRange(sentences[to]) - sentences[from].location)
        }
        let previous = first > 0 ? Self.tidy(ns.substring(with: span(first - 1, first - 1))) : ""
        let next = last + 1 < sentences.count ? Self.tidy(ns.substring(with: span(last + 1, last + 1))) : ""
        isSurrounded = !previous.isEmpty && !next.isEmpty

        // Mark the selection so it can be found again after tidying changes the offsets.
        let own = span(first, last)
        let marked = ns.substring(with: NSRange(location: own.location, length: selected.location - own.location))
            + Self.startMark + ns.substring(with: selected) + Self.endMark
            + ns.substring(with: NSRange(location: NSMaxRange(selected), length: NSMaxRange(own) - NSMaxRange(selected)))
        let tidied = Array(Self.tidy(marked))
        guard let start = tidied.firstIndex(of: Character(Self.startMark)),
              let end = tidied.firstIndex(of: Character(Self.endMark)) else { return nil }
        let whole = tidied.filter { $0 != Character(Self.startMark) && $0 != Character(Self.endMark) }

        let isCertain = passage.offsetIsExact || Self.occurrences(of: selection, in: String(whole)).count == 1

        if whole.count > Self.limit {
            (sentence, selectionInContext) = Self.window(whole, around: start..<(end - 1), limit: Self.limit)
            selectionStart = isCertain ? selectionInContext.lowerBound : nil
            context = sentence
            return
        }
        sentence = String(whole)
        selectionStart = isCertain ? start : nil
        let room = Self.limit - whole.count - 2
        let previousRoom = max(room / 2, room - next.count)
        let before = Self.tail(of: previous, limit: previousRoom)
        let after = Self.head(of: next, limit: room - before.count)
        let shift = before.isEmpty ? 0 : before.count + 1
        selectionInContext = (start + shift)..<(end - 1 + shift)
        context = [before, sentence, after].filter { !$0.isEmpty }.joined(separator: " ")
    }

    static let startMark = "\u{E000}", endMark = "\u{E001}"

    /// The last words of `text` that fit in `limit` characters, after an ellipsis.
    static func tail(of text: String, limit: Int) -> String {
        if text.count <= limit { return text }
        guard limit > 1 else { return "" }
        let kept = text.suffix(limit - 1)
        return "…" + (kept.firstIndex(of: " ").map { kept[kept.index(after: $0)...] } ?? kept)
    }

    /// The first words of `text` that fit in `limit` characters, before an ellipsis.
    static func head(of text: String, limit: Int) -> String {
        if text.count <= limit { return text }
        guard limit > 1 else { return "" }
        let kept = text.prefix(limit - 1)
        return (kept.lastIndex(of: " ").map { kept[..<$0] } ?? kept) + "…"
    }

    /// `limit` characters of `text` centred on `selection`, cut at word boundaries, and where
    /// the selection is in them.
    static func window(_ text: [Character], around selection: Range<Int>, limit: Int) -> (String, Range<Int>) {
        let room = max(limit - selection.count - 2, 0)
        let before = String(text[..<selection.lowerBound]), after = String(text[selection.upperBound...])
        let head = tail(of: before, limit: max(room / 2, room - after.count))
        let window = head + String(text[selection]) + Self.head(of: after, limit: room - head.count)
        return (window, head.count..<(head.count + selection.count))
    }

    /// The first occurrence at or after `offset`, else the last one before it. Apps that cannot
    /// report the exact offset report the start of the text piece holding the selection, so unless
    /// the text is exactly at `offset`, a whole word is preferred: "put" rather than "computer".
    static func locate(_ selection: String, in text: String, near offset: Int) -> NSRange? {
        let found = matches(of: selection, in: text)
        let after = found.filter { $0.location >= offset }
        if let exact = after.first, exact.location == offset { return exact }
        return after.first { isWholeWord($0, in: text) } ?? after.first
            ?? found.last { isWholeWord($0, in: text) } ?? found.last
    }

    /// Whole words when there are any, else parts of words.
    private static func occurrences(of selection: String, in text: String) -> [NSRange] {
        let found = matches(of: selection, in: text)
        let whole = found.filter { isWholeWord($0, in: text) }
        return whole.isEmpty ? found : whole
    }

    private static func matches(of selection: String, in text: String) -> [NSRange] {
        // The selection may span a line break that the passage now shows as a space or a joiner.
        let words = selection.split(whereSeparator: \.isWhitespace).map { NSRegularExpression.escapedPattern(for: String($0)) }
        guard !words.isEmpty, let pattern = try? NSRegularExpression(pattern: words.joined(separator: #"[\s\x{200B}]+"#)) else {
            return []
        }
        return pattern.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map(\.range)
    }

    private static func isWholeWord(_ range: NSRange, in text: String) -> Bool {
        guard let range = Range(range, in: text) else { return false }
        let isWordCharacter = { (character: Character) in character.isLetter || character.isNumber }
        return !(text[..<range.lowerBound].last.map(isWordCharacter) ?? false)
            && !(text[range.upperBound...].first.map(isWordCharacter) ?? false)
    }

    static let bullets = CharacterSet(charactersIn: "•▪■◦‣●○·*-–")

    /// Turns line breaks that only wrap a sentence into spaces. Breaks around blank lines and
    /// before list items stay. The result has the same UTF-16 length as `text`, so offsets stay valid.
    static func unwrapped(_ text: String, _ lineBreaks: Passage.LineBreaks) -> String {
        let lines = text
            .replacingOccurrences(of: "\r\n", with: " \n")
            .replacingOccurrences(of: "[\r\u{2028}\u{2029}]", with: "\n", options: .regularExpression)
            .components(separatedBy: "\n")
        var out = lines[0]
        for (previous, line) in zip(lines, lines.dropFirst()) {
            out += isLineBreak(between: previous, and: line, lineBreaks) ? "\n"
                : previous.range(of: #"\p{L}-$"#, options: .regularExpression) != nil ? joiner : " "
            out += line
        }
        return out
    }

    private static func isLineBreak(between previous: String, and next: String, _ lineBreaks: Passage.LineBreaks) -> Bool {
        let blank = { (line: String) in line.allSatisfy(\.isWhitespace) }
        if blank(previous) || blank(next) { return true }
        let start = next.drop { $0 == " " }
        if let first = start.unicodeScalars.first, bullets.contains(first) { return true }
        if start.range(of: #"^(\d{1,3}[.)]|[a-z][.)]|\(\w{1,3}\))\s"#, options: .regularExpression) != nil { return true }
        if lineBreaks == .separateBlocks {
            // Text typed with line breaks, such as Markdown, still runs on in lower case.
            let ended = previous.range(of: #"[.?!:]["'”’)\]]*\s*$"#, options: .regularExpression) != nil
            return ended || !(start.unicodeScalars.first.map(CharacterSet.lowercaseLetters.contains) ?? false)
        }
        // A sentence wrapped onto the next line usually continues in lower case. Before a capital,
        // only a full-width line is a wrap: short lines are headings or table cells.
        if let first = start.unicodeScalars.first, CharacterSet.lowercaseLetters.contains(first) { return false }
        return previous.count < wrappedLineLength
    }

    /// Lines at least this long are taken to be prose that wrapped at the edge of the column.
    static let wrappedLineLength = 40

    /// Marks a wrap after a hyphen, which joins the two lines without a space. Removed by `tidy`.
    static let joiner = "\u{200B}"

    /// One line with single spaces and no list bullet in front.
    static func tidy(_ text: String) -> String {
        let line = collapsingWhitespace(text.replacingOccurrences(of: joiner, with: ""))
        return String(line.drop { $0 == " " || $0.unicodeScalars.allSatisfy(bullets.contains) })
    }

    static func collapsingWhitespace(_ text: String) -> String {
        text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
