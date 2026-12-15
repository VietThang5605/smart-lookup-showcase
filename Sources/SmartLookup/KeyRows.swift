import AIClient
import SwiftUI

/// Adds, tests and removes the key of one provider.
struct KeyRows: View {
    private enum Status: Equatable {
        case testing, works
        case problem(String)
    }

    let client: ChatClient
    let models: ModelSettings

    /// The end of the stored key. The rest is never kept in the interface.
    @State private var storedKeyEnding: String?
    @State private var typedKey = ""
    @State private var status: Status?
    @State private var testing: Task<Void, Never>?

    private var choice: ModelChoice { models.choice }

    var body: some View {
        Group {
            if let storedKeyEnding {
                LabeledContent("\(choice.provider.name) key") {
                    Text("••••••••\(storedKeyEnding)").monospaced()
                }
                HStack {
                    Button("Test", action: test).disabled(status == .testing)
                    Button("Remove", role: .destructive, action: remove).disabled(status == .testing)
                    statusView
                }
            } else {
                SecureField("\(choice.provider.name) key", text: $typedKey, prompt: Text("Paste it here")).onSubmit(save)
                HStack {
                    Button("Save", action: save).disabled(trimmedKey.isEmpty)
                    statusView
                }
            }
        }
        .onAppear(perform: load)
        // The key may have been changed in the other window that shows it.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            let before = storedKeyEnding
            load()
            if storedKeyEnding != before, status != .testing { status = nil }
        }
        // What was found out about one model says nothing about another.
        .onChange(of: choice) {
            testing?.cancel()
            status = nil
        }
        .onChange(of: status) {
            switch status {
            case nil: break
            case .works: models.keyWasTested(for: choice.provider, works: true)
            case .testing, .problem: models.keyWasTested(for: choice.provider, works: false)
            }
        }
    }

    @ViewBuilder private var statusView: some View {
        switch status {
        case nil: EmptyView()
        case .testing: ProgressView().controlSize(.small)
        case .works: Label("The key works", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .problem(let message): Text(message).foregroundStyle(.red)
        }
    }

    private var trimmedKey: String { typedKey.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func load() {
        do {
            // Short keys are not real ones; show nothing of them.
            storedKeyEnding = try KeychainKey(choice.provider).read().map { $0.count >= 20 ? String($0.suffix(4)) : "" }
        } catch {
            // A key is stored but cannot be read. Show it as stored, so that it can be removed.
            storedKeyEnding = ""
            status = .problem(error.localizedDescription)
        }
    }

    private func save() {
        guard !trimmedKey.isEmpty else { return }
        attempt {
            try KeychainKey(choice.provider).save(trimmedKey)
            typedKey = ""
            load()
            // A mistyped key is better found now than while reading.
            test()
        }
    }

    private func remove() {
        attempt {
            try KeychainKey(choice.provider).remove()
            storedKeyEnding = nil
        }
    }

    private func test() {
        status = .testing
        testing = Task {
            let failure = await client.testKey()
            if !Task.isCancelled { status = failure.map { .problem($0.message(from: choice.provider)) } ?? .works }
        }
    }

    private func attempt(_ change: () throws -> Void) {
        do {
            status = nil
            try change()
        } catch {
            status = .problem(error.localizedDescription)
        }
    }
}
