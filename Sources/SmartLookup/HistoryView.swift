import AppKit
import LookupCore
import SwiftUI

/// **Lookup History** by **Expression**, where the learner saves what they forgot and deletes what they do not need.
struct HistoryView: View {
    /// Everything the list depends on; the list reloads when any of it changes.
    private struct Request: Equatable {
        var history, vocabulary: Int
    }

    let history: LookupHistory
    let vocabulary: Vocabulary
    /// What the learner's own saves did, shown instead of `known`.
    @Binding var saves: [HistoryItem.ID: SaveState]

    @State private var groups: [HistoryGroup] = []
    @State private var expanded: Set<HistoryGroup.ID> = []
    /// What the vocabulary says about each lookup.
    @State private var known: [HistoryItem.ID: SaveStatus] = [:]
    @State private var failed = false
    @State private var problem: String?
    @State private var isConfirmingClear = false

    var body: some View {
        VStack(spacing: 0) {
            List {
                ForEach(groups) { group in
                    DisclosureGroup(isExpanded: isExpanded(group)) {
                        ForEach(group.items) { item in itemRow(item) }
                    } label: {
                        groupRow(group)
                    }
                }
            }
            // A new list when a lookup puts another group on top: an existing one scrolls down as rows
            // are added above, which hides the first. Deleting further down keeps the place.
            .id(groups.first?.id)
            .overlay { emptyMessage }
            Divider()
            HStack {
                Text(problem ?? "Lookups are deleted after \(LookupHistory.daysKept) days. Saved entries stay.")
                    .foregroundStyle(problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                Spacer()
                Button("Clear History…") { isConfirmingClear = true }.disabled(groups.isEmpty)
            }
            .padding(10)
        }
        .confirmationDialog("Delete all lookup history?", isPresented: $isConfirmingClear) {
            Button("Delete History", role: .destructive) {
                change {
                    try history.clear()
                    saves = [:]
                }
            }
        } message: {
            Text("Your saved vocabulary is not affected.")
        }
        .onChange(of: Request(history: history.changes, vocabulary: vocabulary.changes), initial: true, load)
        // Tries again when the window is reopened after a failure.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            if failed { load() }
        }
    }

    private func groupRow(_ group: HistoryGroup) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(group.expression).fontWeight(.medium)
                Text("\(times(group.times)) · last \(group.lastDate, format: .dateTime.day().month().year())")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            // An open group shows this on the lookup itself.
            if !expanded.contains(group.id) { saveLine(group.latest) }
            deleteButton("Delete all lookups of “\(group.expression)”", of: group.items) { try history.delete(group) }
        }
        .padding(.vertical, 2)
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }

    private func itemRow(_ item: HistoryItem) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                if let sentence = item.lookup.sentence {
                    SentenceView(sentence: sentence, mark: item.lookup.markInSentence)
                } else {
                    Text("No context found").foregroundStyle(.secondary)
                }
                Text(item.meaning.explanation)
                Text("\(item.sourceApps.map(\.name).formatted()) · \(item.date, format: .dateTime.day().month().year())\(item.times > 1 ? " · \(times(item.times))" : "")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                saveLine(item)
            }
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            Spacer()
            deleteButton("Delete this lookup", of: [item]) { try history.delete(item) }
        }
        .padding(.vertical, 4)
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }

    private func saveLine(_ item: HistoryItem) -> some View {
        let state = saves[item.id] ?? .known(known[item.id] ?? .notSaved)
        return SaveLine(
            state: state, shortcut: nil, save: { save(item) },
            differentMeaning: {
                if case .done(.addedSentence(let entry, _)) = state {
                    saves[item.id] = vocabulary.stateAfterSeparating(item.lookup, from: entry)
                }
            }
        )
    }

    private func deleteButton(_ help: String, of items: [HistoryItem], _ delete: @escaping () throws -> Void) -> some View {
        Button {
            change {
                try delete()
                for item in items { saves[item.id] = nil }
            }
        } label: { Image(systemName: "trash") }
            .buttonStyle(.borderless)
            .help(help)
            .accessibilityLabel(help)
    }

    @ViewBuilder private var emptyMessage: some View {
        if failed {
            ContentUnavailableView("The history could not be read", systemImage: "exclamationmark.triangle")
        } else if groups.isEmpty {
            ContentUnavailableView(
                "No lookups yet", systemImage: "clock", description: Text("Expressions you look up appear here.")
            )
        }
    }

    private func isExpanded(_ group: HistoryGroup) -> Binding<Bool> {
        Binding(
            get: { expanded.contains(group.id) },
            set: { if $0 { expanded.insert(group.id) } else { expanded.remove(group.id) } }
        )
    }

    private func times(_ count: Int) -> String { count == 1 ? "1 lookup" : "\(count) lookups" }

    private func save(_ item: HistoryItem) {
        saves[item.id] = .saving
        Task {
            let state = await vocabulary.stateAfterSaving(item.lookup)
            // Gone when the lookup was deleted meanwhile; its ID may belong to another one now.
            if saves[item.id] == .saving { saves[item.id] = state }
        }
    }

    private func change(_ work: () throws -> Void) {
        do {
            try work()
            problem = nil
        } catch {
            Log.storage(error)
            problem = "The history could not be changed."
        }
    }

    private func load() {
        do {
            groups = try history.groups()
            let items = groups.flatMap(\.items)
            known = Dictionary(uniqueKeysWithValues: zip(items.map(\.id), try vocabulary.statuses(of: items.map(\.lookup))))
            saves = saves.filter { id, state in
                guard let status = known[id] else { return false }
                if case .saved = status { return !state.isFailure }
                return true
            }
            failed = false
        } catch {
            Log.storage(error)
            groups = []
            failed = true
        }
    }
}
