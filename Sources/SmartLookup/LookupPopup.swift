import AIClient
import AppKit
import LookupCore

/// Runs lookups and keeps the popup showing the current one: its answer, its tab and whether it is saved.
@MainActor
final class LookupPopup {
    private struct Shown {
        var lookup: Lookup
        var save = SaveState.unavailable
        /// Always Meaning first, so that translation does not become a habit.
        var tab = PopupTab.meaning
        let mouse: CGRect
        /// The value of `changes` when its popup opened, which tells one lookup from the next.
        var session: Int
    }

    private let engine: LookupEngine
    private let vocabulary: Vocabulary
    private let models: ModelSettings
    private let popup = Popup()
    private let speaker = Speaker()
    private var shown: Shown?
    private var reading: Task<Void, any Error>?
    /// From the shortcut until there is something to show about the selection.
    private var isReading = false
    /// A tab chosen while the selection was still being read.
    private var earlyTab: PopupTab?
    /// Counts lookups and popup closings, so that a save finishing later does not bring back its popup.
    private var changes = 0
    /// Lookups whose saving failed after their popup was closed or replaced.
    private var failedSaves: [Shown] = []

    var openAccessibilitySettings: () -> Void = {}
    var openSettings: () -> Void = {}

    /// Shown only when the capture is slower than this, so fast lookups do not flicker.
    private static let readingDelay: Duration = .milliseconds(150)

    init(engine: LookupEngine, vocabulary: Vocabulary, models: ModelSettings) {
        self.engine = engine
        self.models = models
        self.vocabulary = vocabulary
        popup.onClose = { [weak self] in
            guard let self else { return }
            changes += 1
            shown = nil
            stopReading()
            engine.cancel()
            // After the popup has finished closing.
            Task { self.showFailedSave() }
        }
    }

    func lookUp() {
        let mouse = CGRect(origin: NSEvent.mouseLocation, size: .zero)
        changes += 1
        let session = changes
        shown = nil
        stopReading()
        isReading = true
        reading = Task {
            try await Task.sleep(for: Self.readingDelay)
            // The sleep may have ended just before this was cancelled.
            try Task.checkCancellation()
            popup.show(.reading, anchor: mouse, actions: actions())
        }
        Task { await engine.lookUp { [self] in show($0, mouse: mouse, session: session) } }
    }

    private func stopReading() {
        reading?.cancel()
        isReading = false
        earlyTab = nil
    }

    private func show(_ outcome: LookupOutcome, mouse: CGRect, session: Int) {
        let tab = earlyTab ?? .meaning
        stopReading()
        guard case .found(let lookup) = outcome else {
            return popup.show(.outcome(outcome), anchor: mouse, actions: actions())
        }
        var shown = shown.flatMap { $0.session == session ? $0 : nil }
            ?? Shown(lookup: lookup, tab: tab, mouse: mouse, session: session)
        shown.lookup = lookup
        if case .explained = lookup.answer {
            do { shown.save = .known(try vocabulary.status(of: lookup)) } catch {
                Log.storage(error)
                shown.save = .known(.notSaved)
            }
        }
        show(shown)
        // A tab opened while the meaning was still loading.
        if let aid = shown.tab.aid { open(aid) }
    }

    private func show(_ new: Shown) {
        shown = new
        popup.show(
            .lookup(new.lookup, new.save, new.tab), anchor: new.lookup.selectionBounds ?? new.mouse, actions: actions()
        )
    }

    private func update(_ change: (inout Shown) -> Void) {
        guard var shown else { return }
        change(&shown)
        show(shown)
    }

    private func retry() {
        guard let shown else { return }
        if let aid = shown.tab.aid, shown.lookup.aids[aid] != nil {
            Task { await engine.retry(aid, of: shown.lookup) { [self] answer in update { $0.lookup.aids[aid] = answer } } }
        } else if case .failed = shown.lookup.answer {
            Task { await engine.retry(shown.lookup) { [self] in show($0, mouse: shown.mouse, session: shown.session) } }
        }
    }

    private func select(_ tab: PopupTab) {
        if isReading { earlyTab = tab }
        guard let shown, shown.tab != tab else { return }
        update { $0.tab = tab }
        if let aid = tab.aid { open(aid) }
    }

    private func open(_ aid: Aid) {
        guard let lookup = shown?.lookup else { return }
        Task { await engine.open(aid, of: lookup) { [self] answer in update { $0.lookup.aids[aid] = answer } } }
    }

    /// May need a request, so the popup can close or show another lookup before it ends. Saving goes on.
    private func save() {
        guard var saving = shown, saving.save.canSave else { return }
        update { $0.save = .saving }
        let change = changes
        Task {
            let state = await vocabulary.stateAfterSaving(saving.lookup)
            if changes == change {
                update { $0.save = state }
            } else if state.isFailure {
                // The learner saw "Saving…" and counts on it, so say so once no other popup is open.
                saving.save = state
                saving.tab = .meaning
                failedSaves.append(saving)
                showFailedSave()
            }
        }
    }

    private func showFailedSave() {
        guard !popup.isOpen, !isReading, !failedSaves.isEmpty else { return }
        var failed = failedSaves.removeFirst()
        failed.session = changes
        show(failed)
    }

    private func differentMeaning() {
        guard let shown, case .done(.addedSentence(let entry, _)) = shown.save else { return }
        update { $0.save = vocabulary.stateAfterSeparating(shown.lookup, from: entry) }
    }

    private func actions() -> PopupActions {
        PopupActions(
            provider: models.provider,
            openAccessibilitySettings: { [weak self] in
                self?.popup.close()
                self?.openAccessibilitySettings()
            },
            openSettings: { [weak self] in
                self?.popup.close()
                self?.openSettings()
            },
            retry: { [weak self] in self?.retry() },
            save: { [weak self] in self?.save() },
            differentMeaning: { [weak self] in self?.differentMeaning() },
            select: { [weak self] in self?.select($0) },
            speak: { [weak self] in self?.speaker.say($0) }
        )
    }
}
