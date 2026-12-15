import AppKit
import LookupCore
import SwiftUI

/// The **Vocabulary Entries** the learner saved.
struct VocabularyView: View {
    /// Everything the list depends on; the list reloads when any of it changes.
    private struct Request: Equatable {
        var search: String
        var order: Vocabulary.Order
        var changes: Int
    }

    let vocabulary: Vocabulary

    @State private var search = ""
    @State private var order = Vocabulary.Order.newestFirst
    @State private var entries: [VocabularyEntry] = []
    @State private var failed = false
    @State private var selected: VocabularyEntry.ID?

    var body: some View {
        HSplitView {
            VStack(spacing: 8) {
                TextField("Search", text: $search, prompt: Text("Search"))
                    .textFieldStyle(.roundedBorder)
                Picker("Sort", selection: $order) {
                    Text("Newest first").tag(Vocabulary.Order.newestFirst)
                    Text("Oldest first").tag(Vocabulary.Order.oldestFirst)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                List(entries, selection: $selected) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.meaning.expression)
                        Text(entry.created, format: .dateTime.day().month().year())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                // A new list for new rows: an existing one scrolls down as rows are added above,
                // even when everything fits, which hides the first row.
                .id(entries.map(\.id))
                .overlay { emptyMessage }
            }
            .padding(10)
            .frame(minWidth: 220, idealWidth: 260, maxWidth: 360, maxHeight: .infinity)

            Group {
                if let entry = entries.first(where: { $0.id == selected }) {
                    EntryView(entry: entry)
                } else {
                    Text(entries.isEmpty ? "" : "Select an entry").foregroundStyle(.secondary)
                }
            }
            .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: Request(search: search, order: order, changes: vocabulary.changes), initial: true, load)
        // Tries again when the window is reopened after a failure.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            if failed { load() }
        }
    }

    @ViewBuilder private var emptyMessage: some View {
        if failed {
            Text("The vocabulary could not be read.").foregroundStyle(.secondary)
        } else if entries.isEmpty {
            Text(search.isEmpty ? "Nothing saved yet. Press ⌘S in the popup to keep an expression." : "No matches")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding()
        }
    }

    private func load() {
        do {
            entries = try vocabulary.entries(searching: search, order: order)
            failed = false
        } catch {
            entries = []
            failed = true
        }
    }
}

private struct EntryView: View {
    let entry: VocabularyEntry

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(entry.meaning.expression).font(.title2.weight(.semibold))
                if !entry.meaning.details.isEmpty {
                    Text(entry.meaning.details).foregroundStyle(.secondary)
                }
                Text(entry.meaning.explanation)
                Text("Saved \(entry.created, format: .dateTime.day().month().year())")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Divider()
                if entry.encounters.isEmpty {
                    Text("Saved without a sentence").foregroundStyle(.secondary)
                }
                ForEach(entry.encounters, id: \.sentence) { encounter in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(encounter.sentence)
                        Text("\(encounter.sourceApp.name) · \(encounter.date, format: .dateTime.day().month().year())")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .textSelection(.enabled)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
