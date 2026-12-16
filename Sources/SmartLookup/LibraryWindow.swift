import AppKit
import LookupCore
import SwiftUI

/// The window where the learner goes back to their **Vocabulary Entries** and **Lookup History**.
@MainActor
final class LibraryWindow {
    enum Section: Hashable {
        case vocabulary, history
    }

    @Observable final class Model {
        var section = Section.vocabulary
        /// What saving from History did. Kept here, so that a failure is still shown after visiting
        /// the other section.
        var saves: [HistoryItem.ID: SaveState] = [:]
    }

    private let vocabulary: Vocabulary
    private let history: LookupHistory
    private let model = Model()
    private let speaker = Speaker()
    private var window: NSWindow?

    init(vocabulary: Vocabulary, history: LookupHistory) {
        self.vocabulary = vocabulary
        self.history = history
    }

    func show(_ section: Section) {
        model.section = section
        // Old results are not news any more when the window is opened again.
        if window?.isVisible != true { model.saves = model.saves.filter { $0.value == .saving || $0.value.isFailure } }
        let window = self.window ?? makeWindow()
        self.window = window
        NSApplication.shared.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 780, height: 520),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
        )
        window.title = "Smart Lookup"
        window.contentView = NSHostingView(rootView: LibraryView(vocabulary: vocabulary, history: history, model: model) { [speaker] in speaker.say($0) })
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }
}

struct LibraryView: View {
    let vocabulary: Vocabulary
    let history: LookupHistory
    @Bindable var model: LibraryWindow.Model
    let speak: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            Picker("Section", selection: $model.section) {
                Text("Vocabulary").tag(LibraryWindow.Section.vocabulary)
                Text("History").tag(LibraryWindow.Section.history)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .padding(10)
            Divider()
            switch model.section {
            case .vocabulary: VocabularyView(vocabulary: vocabulary, speak: speak)
            case .history: HistoryView(history: history, vocabulary: vocabulary, saves: $model.saves)
            }
        }
        .frame(minWidth: 560, minHeight: 360)
    }
}
