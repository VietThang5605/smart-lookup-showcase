import AIClient
import SwiftUI

/// Chooses the provider that explains, its model and its key.
struct ModelRows: View {
    let client: ChatClient
    @Bindable var models: ModelSettings

    /// A provider that is chosen only after its warning is accepted.
    @State private var warned: Provider?
    @State private var isTypingModel = false
    @State private var typedModel = ""

    private var provider: Provider { models.provider }
    private var isListed: Bool { provider.models.contains { $0.id == models.choice.modelID } }

    /// Nil stands for a model that is not listed.
    private var listedModel: Binding<String?> {
        Binding {
            isListed && !isTypingModel ? models.choice.modelID : nil
        } set: { model in
            isTypingModel = model == nil
            if let model { models.choose(model: model, for: provider) } else { resetTypedModel() }
        }
    }

    var body: some View {
        Group {
            Picker("AI provider", selection: Binding(get: { provider }, set: { choose($0) })) {
                ForEach(Provider.allCases, id: \.self) { Text($0.name).tag($0) }
            }
            .alert("Use Gemini?", isPresented: Binding(get: { warned != nil }, set: { if !$0 { warned = nil } }), presenting: warned) { provider in
                Button("Use \(provider.name)") {
                    models.acceptWarning(for: provider)
                    models.provider = provider
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("On Gemini's free tier, Google may use the text you look up to improve its products, and people may read it. Google advises against sending anything private. This does not apply to paid use.")
            }
            if provider.models.count == 1, !provider.hasOtherModels {
                LabeledContent("Model", value: provider.models[0].name)
            } else {
                Picker("Model", selection: listedModel) {
                    ForEach(provider.models) { Text($0.name).tag(String?.some($0.id)) }
                    if provider.hasOtherModels { Text(isListed ? "Other…" : models.choice.modelID).tag(String?.none) }
                }
            }
            if provider.hasOtherModels, isTypingModel || !isListed {
                HStack {
                    TextField("Model ID", text: $typedModel, prompt: Text("company/model:free")).onSubmit(useTypedModel)
                    Button("Use", action: useTypedModel).disabled(typedModel.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            if let note = provider.privacyNote {
                Text(note).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            // A new view for each provider, so that no typed key ends up with another one.
            KeyRows(client: client, models: models).id(provider)
        }
        .onAppear(perform: resetTypedModel)
        .onChange(of: provider) {
            isTypingModel = false
            resetTypedModel()
        }
    }

    private func resetTypedModel() {
        typedModel = isListed ? "" : models.choice.modelID
    }

    private func choose(_ provider: Provider) {
        if models.needsWarning(for: provider) { warned = provider } else { models.provider = provider }
    }

    private func useTypedModel() {
        models.choose(model: typedModel, for: provider)
        isTypingModel = false
    }
}

private extension Provider {
    /// What the learner should know before sending text there.
    var privacyNote: String? {
        switch self {
        case .openAI: nil
        case .gemini: "On the free tier, Google may use what you look up to improve its products."
        case .deepSeek: "DeepSeek stores data in China, and its privacy policy allows using it to improve its models."
        case .openRouter: "OpenRouter passes your text on to another company. Those that offer free models may train on it; your OpenRouter privacy settings decide whether that is allowed. Free models are limited to 50 requests a day, or 1,000 after buying 10 credits."
        }
    }
}
