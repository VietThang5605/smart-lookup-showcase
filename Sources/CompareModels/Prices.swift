import AIClient

/// US dollars per million tokens, from each provider's price page on 2026-12-15. DeepSeek's are the
/// prices at its peak hours, which are twice the others.
let prices: [String: (input: Double, output: Double)] = [
    "gpt-6-luna": (0.10, 0.50),
    "gemini-3.5-flash-lite": (0.30, 2.50),
    // Both double on 2027-01-01.
    "gemini-3.6-flash": (0.75, 3.75),
    "gemini-3.8-flash": (0.75, 3.75),
    "deepseek-flash": (0.30, 1.20),
]

/// Nil when the price is not known.
func cost(of usage: Usage, with choice: ModelChoice) -> Double? {
    if choice.modelID.hasSuffix(":free") { return 0 }
    return prices[choice.modelID].map { (Double(usage.inputTokens) * $0.input + Double(usage.outputTokens) * $0.output) / 1_000_000 }
}
