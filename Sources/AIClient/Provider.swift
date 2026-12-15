import Foundation

/// A company whose models the learner can use with their own key. All of them speak OpenAI's Chat
/// Completions format, with the differences listed here.
///
/// Addresses, models and parameters were checked on 2026-12-15 against:
/// - OpenAI: developers.openai.com/api/docs/models
/// - Gemini: ai.google.dev/gemini-api/docs/openai, /models and /thinking
/// - DeepSeek: api-docs.deepseek.com, /guides/json_mode and /guides/thinking_mode
/// - OpenRouter: openrouter.ai/docs and openrouter.ai/api/v1/models
public enum Provider: String, Sendable, CaseIterable {
    /// The raw values name the Keychain items and stored settings, so they must not change.
    case openAI = "openai", gemini, deepSeek = "deepseek", openRouter = "openrouter"

    public var name: String {
        switch self {
        case .openAI: "OpenAI"
        case .gemini: "Gemini"
        case .deepSeek: "DeepSeek"
        case .openRouter: "OpenRouter"
        }
    }

    /// Where the learner creates a key.
    public var keyPage: URL {
        switch self {
        case .openAI: URL(string: "https://platform.openai.com/api-keys")!
        case .gemini: URL(string: "https://aistudio.google.com/apikey")!
        case .deepSeek: URL(string: "https://platform.deepseek.com/api_keys")!
        case .openRouter: URL(string: "https://openrouter.ai/settings/keys")!
        }
    }

    /// Only the fast, cheap models, which are enough for short explanations, with the default first.
    public var models: [Model] {
        switch self {
        case .openAI: [
            Model(id: "gpt-6-luna", name: "GPT-6 Luna", parameters: #""reasoning_effort": "none""#),
        ]
        case .gemini: [
            Model(id: "gemini-3.5-flash-lite", name: "Gemini 3.5 Flash-Lite", parameters: #""reasoning_effort": "minimal""#, thinks: true),
            Model(id: "gemini-3.6-flash", name: "Gemini 3.6 Flash", parameters: #""reasoning_effort": "minimal""#, thinks: true),
            Model(id: "gemini-3.8-flash", name: "Gemini 3.8 Flash", parameters: #""reasoning_effort": "low""#, thinks: true),
        ]
        case .deepSeek: [
            Model(id: "deepseek-flash", name: "DeepSeek Flash", parameters: #""thinking": {"type": "disabled"}"#, followsSchema: false),
        ]
        case .openRouter: [
            Model(id: "google/gemma-4-31b-it:free", name: "Gemma 4 31B (free)", parameters: #""reasoning": {"effort": "none"}"#, followsSchema: false),
            Model(id: "nvidia/nemotron-3.5-super-vl:free", name: "Nemotron 3.5 Super (free)", parameters: #""reasoning": {"effort": "none"}"#),
        ]
        }
    }

    /// Whether models that are not listed can be used by typing their ID.
    public var hasOtherModels: Bool { self == .openRouter }

    /// Whether the learner must be told, before choosing it, what may happen to their text.
    var hasWarning: Bool { self == .gemini }

    /// JSON that limits the length of an answer. Only OpenAI has replaced "max_tokens", and only it
    /// stores answers unless told not to.
    func lengthParameters(_ tokens: Int) -> String {
        self == .openAI ? #""store": false, "max_completion_tokens": \#(tokens)"# : #""max_tokens": \#(tokens)"#
    }

    var endpoint: URL {
        switch self {
        case .openAI: URL(string: "https://api.openai.com/v1/chat/completions")!
        case .gemini: URL(string: "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions")!
        case .deepSeek: URL(string: "https://api.deepseek.com/chat/completions")!
        case .openRouter: URL(string: "https://openrouter.ai/api/v1/chat/completions")!
        }
    }
}

public struct Model: Sendable, Identifiable {
    public let id: String
    public let name: String
    /// JSON that turns thinking off, or as low as the model allows.
    let parameters: String
    /// Whether it thinks before it answers even so, which takes time and counts towards the length limit.
    public let thinks: Bool
    /// Otherwise it only promises valid JSON, and the instructions have to name the fields.
    let followsSchema: Bool

    init(id: String, name: String, parameters: String, thinks: Bool = false, followsSchema: Bool = true) {
        self.id = id
        self.name = name
        self.parameters = parameters
        self.thinks = thinks
        self.followsSchema = followsSchema
    }
}

/// The provider and model that answer a request.
public struct ModelChoice: Sendable, Equatable {
    public let provider: Provider
    /// As the provider calls it.
    public let modelID: String

    /// Without a model, the provider's default.
    public init(_ provider: Provider, model: String? = nil) {
        self.provider = provider
        modelID = model ?? provider.models[0].id
    }

    /// A model that is not listed may insist on thinking and may not follow a schema.
    public var model: Model {
        provider.models.first { $0.id == modelID }
            ?? Model(id: modelID, name: modelID, parameters: #""reasoning": {"effort": "low", "exclude": true}"#, thinks: true, followsSchema: false)
    }
}
