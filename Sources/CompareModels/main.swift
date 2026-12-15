// Explains the same made-up sentences with several models and writes a page to rate the answers on
// without seeing which model wrote them. Run it with "make compare-models"; see docs/guide.md.
import AIClient
import Foundation
import LookupCore
import Synchronization

let usageText = """
    Usage: CompareModels [--dry-run] [--limit COUNT] [--models ID,ID…]

    --dry-run   Show the sentences, models and expected cost, and stop.
    --limit     Use only the first sentences.
    --models    Use these models instead of the usual ones. An ID that is not listed goes to OpenRouter.
    """

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

var arguments = Array(CommandLine.arguments.dropFirst())
var isDryRun = false, limit = Case.all.count, wanted: [String]?
while !arguments.isEmpty {
    let argument = arguments.removeFirst()
    func value() -> String {
        if arguments.isEmpty { fail(usageText) }
        return arguments.removeFirst()
    }
    switch argument {
    case "--dry-run": isDryRun = true
    case "--limit":
        guard let count = Int(value()), count > 0 else { fail(usageText) }
        limit = count
    case "--models": wanted = value().split(separator: ",").map(String.init)
    default: fail(usageText)
    }
}

let cases = Array(Case.all.prefix(limit))
let known = Provider.allCases.flatMap { provider in provider.models.map { ModelChoice(provider, model: $0.id) } }
// The candidates for the default of new installations.
let usual = [Provider.openAI, .gemini, .deepSeek].map { ModelChoice($0) }
let requested = wanted.map { $0.map { id in known.first { $0.modelID == id } ?? ModelChoice(.openRouter, model: id) } } ?? usual
let choices = requested.filter { KeychainKey($0.provider).isStored }

print("Sentences:")
for item in cases {
    let saved = item.saved.map { " (saved: \($0.meaning.explanation) \($0.isSame ? "same" : "different") sense)" } ?? ""
    print("  [\(item.kind.rawValue)] \(item.selection): \(item.sentence)\(saved)")
}
print("\nModels, with the cost expected for \(cases.count) requests each:")
var expected = 0.0, hasUnknownPrice = false
for choice in requested {
    guard choices.contains(choice) else {
        print("  \(choice.modelID): skipped, because Settings has no \(choice.provider.name) key")
        continue
    }
    // About what a lookup has used so far, with room for thinking.
    let guess = Usage(inputTokens: 650 * cases.count, outputTokens: (choice.model.thinks ? 600 : 100) * cases.count)
    let price = cost(of: guess, with: choice)
    expected += price ?? 0
    if price == nil { hasUnknownPrice = true }
    print("  \(choice.modelID): \(price.map { String(format: "$%.4f", $0) } ?? "price unknown")")
}
print(String(format: "Expected total: $%.4f", expected) + (hasUnknownPrice ? " plus the models whose price is unknown" : ""))
if isDryRun { exit(0) }
if choices.isEmpty { fail("\nNo model can be asked. Add a key in Settings first.") }
print("\nSend these sentences to these providers? Type yes: ", terminator: "")
guard readLine() == "yes" else { fail("Nothing was sent.") }

// Read before anything is timed, because macOS asks the learner to allow it.
print("If macOS asks whether CompareModels may use your keys, choose Allow.")
var keys: [Provider: String] = [:]
for provider in Set(choices.map(\.provider)) {
    do { keys[provider] = try KeychainKey(provider).read() } catch { fail("The \(provider.name) key could not be read. Nothing was sent.") }
}

struct Outcome: Codable, Sendable {
    var model: String, sentence: String, selection: String, kind: String
    var expression = "", partOfSpeech = "", ipa = "", explanation = ""
    var failure: String?
    /// Seconds until the first word of the explanation, and until the end.
    var firstText: Double?, total = 0.0
    var inputTokens = 0, outputTokens = 0
    var cost: Double?
    var isExpectedExpression = false
    /// Nil when there was nothing to match.
    var isMatchRight: Bool?
}

let rateLimited = "\(ExplanationFailure.rateLimited)"

func ask(_ choice: ModelChoice, key: String?, about item: Case) async -> Outcome {
    let used = Mutex<Usage?>(nil), entry = 1
    let client = ChatClient(choice: { choice }, onUsage: { usage in used.withLock { $0 = usage } }) { _ in key }
    var outcome = Outcome(model: choice.modelID, sentence: item.sentence, selection: item.selection, kind: item.kind.rawValue)
    let clock = ContinuousClock(), start = clock.now
    func elapsed() -> Double { (clock.now - start) / .seconds(1) }
    do {
        var last: Reply?
        for try await reply in client.explain(item.question(entry: entry)) {
            if outcome.firstText == nil, !reply.meaning.explanation.isEmpty { outcome.firstText = elapsed() }
            last = reply
        }
        if let last {
            outcome.expression = last.meaning.expression
            outcome.partOfSpeech = last.meaning.partOfSpeech
            outcome.ipa = last.meaning.ipa
            outcome.explanation = last.meaning.explanation
            outcome.isExpectedExpression = last.meaning.expression.lowercased() == item.expression
            outcome.isMatchRight = item.saved.map { $0.isSame == (last.matchedEntry == entry) }
        }
    } catch {
        outcome.failure = "\(error)"
    }
    outcome.total = elapsed()
    if let usage = used.withLock({ $0 }) {
        outcome.inputTokens = usage.inputTokens
        outcome.outputTokens = usage.outputTokens
        outcome.cost = cost(of: usage, with: choice)
    }
    return outcome
}

// Providers side by side, but one request at a time each, as a learner would send them.
let outcomes = await withTaskGroup(of: [Outcome].self) { group in
    for (provider, choices) in Dictionary(grouping: choices, by: \.provider) {
        let key = keys[provider]
        group.addTask {
            var outcomes: [Outcome] = []
            for choice in choices {
                for (index, item) in cases.enumerated() {
                    var outcome = await ask(choice, key: key, about: item)
                    if outcome.failure == rateLimited {
                        try? await Task.sleep(for: .seconds(60))
                        outcome = await ask(choice, key: key, about: item)
                    }
                    // Probably the limit of a day, which the other sentences would not get past either.
                    if outcome.failure == rateLimited {
                        print("  \(choice.modelID): stopped by its rate limit after \(index) of \(cases.count) sentences")
                        break
                    }
                    outcomes.append(outcome)
                    // Free tiers allow few requests a minute.
                    if provider == .gemini || provider == .openRouter { try? await Task.sleep(for: .seconds(4)) }
                }
                print("  \(choice.modelID): done")
            }
            return outcomes
        }
    }
    var all: [Outcome] = []
    for await outcomes in group { all += outcomes }
    return all
}

func median(_ values: [Double]) -> String {
    values.isEmpty ? "-" : String(format: "%.2f s", values.sorted()[values.count / 2])
}

print("\nModel | answered | failed | expected expression | right match | first text | total | cost")
for choice in choices {
    let own = outcomes.filter { $0.model == choice.modelID }, answered = own.filter { $0.failure == nil }
    let matches = answered.compactMap(\.isMatchRight)
    let costs = own.compactMap(\.cost)
    print([
        choice.modelID, "\(answered.count)/\(cases.count)", "\(own.count - answered.count)", "\(answered.filter(\.isExpectedExpression).count)/\(own.count)",
        "\(matches.filter { $0 }.count)/\(own.count { $0.kind == Case.Kind.match.rawValue })", median(answered.compactMap(\.firstText)),
        median(answered.map(\.total)), costs.isEmpty ? "unknown" : String(format: "$%.5f", costs.reduce(0, +)),
    ].joined(separator: " | "))
}

let stamp = Date.now.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)", timeZone: .current, calendar: .current))
let folder = URL(filePath: ".scratch/compare-models/\(stamp)")
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
try encoder.encode(outcomes).write(to: folder.appending(path: "results.json"))
try Data(ratingPage(for: outcomes).utf8).write(to: folder.appending(path: "rate.html"))
print("\nRate the answers: open \(folder.path())/rate.html\nAll results: \(folder.path())/results.json")
