import LookupCore
import SwiftUI

/// What the line under a lookup shows about saving it.
enum SaveState: Equatable {
    /// There is no **Explanation** to save yet.
    case unavailable
    case known(SaveStatus)
    case saving
    case done(SaveResult)
    case separated
    case failed(String)

    var isFailure: Bool { if case .failed = self { true } else { false } }

    var canSave: Bool {
        switch self {
        case .known(.notSaved), .known(.worthSaving), .known(.matched), .failed: true
        case .unavailable, .known(.saved), .saving, .done, .separated: false
        }
    }
}

extension Vocabulary {
    func stateAfterSaving(_ lookup: Lookup) async -> SaveState {
        do {
            return try await save(lookup).map(SaveState.done) ?? .unavailable
        } catch {
            Log.storage(error)
            return .failed(error is ExplanationFailure ? "Could not compare it with your saved entries." : "Could not be saved.")
        }
    }

    /// `entry` is the one that saving added the lookup to.
    func stateAfterSeparating(_ lookup: Lookup, from entry: VocabularyEntry.ID) -> SaveState {
        do {
            try separate(lookup, from: entry)
            return .separated
        } catch {
            Log.storage(error)
            return .failed("Could not be changed.")
        }
    }
}

struct SaveLine: View {
    let state: SaveState
    /// The keys that save, if any.
    let shortcut: String?
    let save: () -> Void
    let differentMeaning: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            switch state {
            case .unavailable, .known(.notSaved):
                saveButton("Save")
            case .known(.worthSaving(let lookups)):
                saveButton("Save")
                Text("Looked up \(lookups) times. Worth keeping?").foregroundStyle(.secondary)
            case .known(.matched(let sentences)):
                saved("Saved" + count(sentences))
                saveButton("Add sentence")
            case .known(.saved(let sentences)), .done(.alreadySaved(let sentences)):
                saved("Saved" + count(sentences))
            case .saving:
                ProgressView().controlSize(.small)
                Text("Saving…").foregroundStyle(.secondary)
            case .done(.newEntry), .separated:
                saved("Saved as a new entry")
            case .done(.addedSentence(_, let sentences)):
                saved("Added" + count(sentences))
                Button("Different meaning", action: differentMeaning)
            case .failed(let message):
                saveButton("Save")
                Text(message).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(minHeight: 22)
    }

    private func saveButton(_ title: String) -> some View {
        Button(shortcut.map { "\(title)  \($0)" } ?? title, action: save).disabled(!state.canSave).fixedSize()
    }

    private func saved(_ text: String) -> some View {
        Label(text, systemImage: "checkmark.circle.fill").foregroundStyle(.secondary).fixedSize()
    }

    /// An entry saved without context has no sentence to count.
    private func count(_ sentences: Int) -> String {
        switch sentences {
        case 0: ""
        case 1: " · 1 sentence"
        default: " · \(sentences) sentences"
        }
    }
}
