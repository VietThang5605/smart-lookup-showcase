import Foundation
import LookupCore
import Observation

/// Which provider and model the learner chose. Only the learner changes it, never the app, so that
/// text goes nowhere else. Every change is stored at once.
@MainActor @Observable
public final class ModelSettings {
    public var provider: Provider {
        didSet { storage.set(provider.rawValue, forKey: "provider") }
    }
    /// Kept for each provider, so that switching back needs no new choice.
    private var models: [Provider: String]
    private var doubtfulKeys: Set<Provider> = []
    private var acceptedWarnings: Set<Provider> {
        didSet { storage.set(acceptedWarnings.map(\.rawValue).sorted(), forKey: "acceptedProviderWarnings") }
    }

    @ObservationIgnored private let storage: any PreferenceStorage

    public init(in storage: any PreferenceStorage) {
        self.storage = storage
        provider = (storage.object(forKey: "provider") as? String).flatMap(Provider.init) ?? .openAI
        models = Dictionary(uniqueKeysWithValues: Provider.allCases.compactMap { provider in
            (storage.object(forKey: Self.modelKey(provider)) as? String).map { (provider, $0) }
        })
        let accepted = storage.object(forKey: "acceptedProviderWarnings") as? [String] ?? []
        acceptedWarnings = Set(accepted.compactMap(Provider.init))
    }

    public var choice: ModelChoice { ModelChoice(provider, model: model(for: provider)) }

    /// The default when nothing was chosen or the chosen model is no longer offered.
    public func model(for provider: Provider) -> String {
        let chosen = models[provider] ?? ""
        let exists = provider.models.contains { $0.id == chosen } || (provider.hasOtherModels && !chosen.isEmpty)
        return exists ? chosen : provider.models[0].id
    }

    public func choose(model: String, for provider: Provider) {
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        models[provider] = model
        storage.set(model, forKey: Self.modelKey(provider))
    }

    /// Whether the key of the chosen provider failed its last test, or is still being tested.
    public var hasDoubtfulKey: Bool { doubtfulKeys.contains(provider) }

    public func keyWasTested(for provider: Provider, works: Bool) {
        if works { doubtfulKeys.remove(provider) } else { doubtfulKeys.insert(provider) }
    }

    /// Whether the learner still has to be told what the provider may do with their text.
    public func needsWarning(for provider: Provider) -> Bool {
        provider.hasWarning && !acceptedWarnings.contains(provider)
    }

    public func acceptWarning(for provider: Provider) {
        acceptedWarnings.insert(provider)
    }

    private static func modelKey(_ provider: Provider) -> String { "model.\(provider.rawValue)" }
}
