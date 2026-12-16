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
    let speak: (String) -> Void

    @State private var search = ""
    @State private var order = Vocabulary.Order.newestFirst
    @State private var entries: [VocabularyEntry] = []
    @State private var failed = false
    @State private var selected: VocabularyEntry.ID?

    var body: some View {
        HSplitView {
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    TextField("Search", text: $search, prompt: Text("Search"))
                        .textFieldStyle(.roundedBorder)
                    Menu {
                        Picker("Sort", selection: $order) {
                            Text("Newest first").tag(Vocabulary.Order.newestFirst)
                            Text("Oldest first").tag(Vocabulary.Order.oldestFirst)
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Sort")
                    .accessibilityLabel("Sort")
                }
                List(entries, selection: $selected) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.meaning.expression).fontWeight(.medium)
                        Text(entry.meaning.explanation)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.vertical, 3)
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
                    EntryView(entry: entry, speak: speak)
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
            ContentUnavailableView("The vocabulary could not be read", systemImage: "exclamationmark.triangle")
        } else if entries.isEmpty {
            if search.isEmpty {
                ContentUnavailableView(
                    "Nothing saved yet", systemImage: "bookmark", description: Text("Press ⌘S in the popup to keep an expression.")
                )
            } else {
                ContentUnavailableView.search(text: search)
            }
        }
    }

    private func load() {
        do {
            entries = try vocabulary.entries(searching: search, order: order)
            failed = false
            // Something to read at once, also when a search leaves out the selected entry.
            if !entries.contains(where: { $0.id == selected }) { selected = entries.first?.id }
        } catch {
            entries = []
            failed = true
        }
    }
}

private struct EntryView: View {
    let entry: VocabularyEntry
    let speak: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(entry.meaning.expression).font(.title.weight(.semibold))
                        SpeakButton { speak(entry.meaning.expression) }
                    }
                    if !entry.meaning.details.isEmpty {
                        Text(entry.meaning.details).foregroundStyle(.secondary)
                    }
                }
                Text(entry.meaning.explanation).font(.title3).lineSpacing(3)
                VStack(alignment: .leading, spacing: 14) {
                    Text(entry.encounters.isEmpty ? "Saved without a sentence" : "Where you met it")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    ForEach(entry.encounters, id: \.sentence) { encounter in
                        VStack(alignment: .leading, spacing: 4) {
                            SentenceView(sentence: encounter.sentence, mark: encounter.markInSentence(of: entry.meaning.expression))
                            Text("\(encounter.sourceApp.name) · \(encounter.date, format: .dateTime.day().month().year())")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.leading, 10)
                        }
                    }
                }
                Text("Saved \(entry.created, format: .dateTime.day().month().year())")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .textSelection(.enabled)
            .padding(24)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
