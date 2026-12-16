import AIClient
import Carbon.HIToolbox
import LookupCore
import SwiftUI

enum PopupContent: Equatable {
    case reading
    /// There is no lookup to show.
    case outcome(LookupOutcome)
    case lookup(Lookup, SaveState, PopupTab)
}

enum PopupTab: CaseIterable {
    case meaning, illustration, translation

    /// What the tab has to ask for. Nil for Meaning, which every lookup has.
    var aid: Aid? {
        switch self {
        case .meaning: nil
        case .illustration: .illustration
        case .translation: .translation
        }
    }

    var title: String {
        switch self {
        case .meaning: "Meaning"
        case .illustration: "Picture it"
        case .translation: "Tiếng Việt"
        }
    }

    /// Shown until the answer starts to arrive.
    var progress: String {
        switch self {
        case .meaning: "Explaining…"
        case .illustration: "Picturing…"
        case .translation: "Translating…"
        }
    }

    /// Pressed with Control.
    var keyCode: Int {
        switch self {
        case .meaning: kVK_ANSI_1
        case .illustration: kVK_ANSI_2
        case .translation: kVK_ANSI_3
        }
    }

    var keys: String { "⌃\((Self.allCases.firstIndex(of: self) ?? 0) + 1)" }
}

struct PopupActions {
    /// Who is asked, for messages about failures. A popup closes before Settings can change it.
    var provider: Provider
    var openAccessibilitySettings: () -> Void
    var openSettings: () -> Void
    var retry: () -> Void
    var save: () -> Void
    var differentMeaning: () -> Void
    var select: (PopupTab) -> Void
    var speak: (String) -> Void
}

struct PopupView: View {
    let content: PopupContent
    let actions: PopupActions

    static let width: CGFloat = 340

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch content {
            case .reading:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Reading…").foregroundStyle(.secondary)
                }
            case .lookup(let lookup, let saveState, let tab):
                LookupView(lookup: lookup, tab: tab, actions: actions)
                // There is nothing to save after a failure.
                if !lookup.hasFailed {
                    Divider()
                    SaveLine(state: saveState, shortcut: "⌘S", fillsWidth: true, save: actions.save, differentMeaning: actions.differentMeaning)
                }
            case .outcome(.selectionTooLong):
                MessageView(symbol: "text.word.spacing", title: "The selection is too long", detail: "Select a word or short phrase.")
            case .outcome(.nothingSelected):
                MessageView(symbol: "character.cursor.ibeam", title: "No text is selected", detail: "Select a word or short phrase first.")
            case .outcome(.secureInput):
                MessageView(symbol: "lock.fill", title: "Password fields are never read")
            case .outcome(.excludedApp(let app)):
                MessageView(
                    symbol: "hand.raised.fill", title: "\(app.name) is never read", detail: "It is on your list in Settings.",
                    button: "Open Settings", action: actions.openSettings
                )
            case .outcome(.accessibilityNotGranted):
                MessageView(
                    symbol: "accessibility", title: "Smart Lookup needs Accessibility permission to read your selection",
                    detail: "Turn on Smart Lookup in System Settings › Privacy & Security › Accessibility, then try again.",
                    button: "Open Accessibility Settings", action: actions.openAccessibilitySettings
                )
            case .outcome(.found):
                EmptyView()
            }
        }
        .padding(14)
        .frame(width: Self.width, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
    }
}

/// Why there is no lookup, and what to do about it.
private struct MessageView: View {
    let symbol: String
    let title: String
    var detail: String?
    var button: String?
    var action: () -> Void = {}

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 18).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).fontWeight(.medium)
                if let detail { Text(detail).foregroundStyle(.secondary) }
                if let button { Button(button, action: action).buttonStyle(MainButtonStyle()).padding(.top, 6) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The **Expression**, then what the open tab says about it, filled in as it arrives.
private struct LookupView: View {
    /// What the open tab has to show.
    private enum Content {
        case waiting
        case text(String)
        case failed(ExplanationFailure)
    }

    let lookup: Lookup
    let tab: PopupTab
    let actions: PopupActions

    private var meaning: Meaning? {
        switch lookup.answer {
        case .partial(let meaning), .explained(let meaning): meaning
        case .loading, .failed: nil
        }
    }

    /// Nil until the expression arrives.
    private var expression: String? { meaning.flatMap { $0.expression.isEmpty ? nil : $0.expression } }

    private var content: Content {
        // Every tab is about the expression, so without it they all show the same problem.
        if case .failed(let failure) = lookup.answer { return .failed(failure) }
        guard let aid = tab.aid else {
            return meaning.flatMap { $0.explanation.isEmpty ? nil : .text($0.explanation) } ?? .waiting
        }
        return switch lookup.aids[aid] {
        case nil, .loading: .waiting
        case .partial(let text), .ready(let text): .text(text)
        case .failed(let failure): .failed(failure)
        }
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(PopupTab.allCases, id: \.self) { tabButton($0) }
        }
        .padding(2)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                // The selection stands in until the expression arrives.
                Text(expression ?? lookup.selection)
                    .font(.title2.weight(.semibold))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if case .explained(let meaning) = lookup.answer {
                    SpeakButton { actions.speak(meaning.expression) }
                }
            }
            if let meaning, !meaning.details.isEmpty {
                Text(meaning.details).font(.callout).foregroundStyle(.secondary)
            }
        }
        switch content {
        case .waiting:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(tab.progress).foregroundStyle(.secondary)
            }
        case .text(let text):
            Text(text)
                .font(.system(size: 14))
                .lineSpacing(2)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        case .failed(let failure):
            Label(failure.message(from: actions.provider), systemImage: "exclamationmark.triangle")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if failure != .missingKey { Button("Retry", action: actions.retry) }
                if failure.isFixedInSettings { Button("Open Settings", action: actions.openSettings) }
            }
        }
        if let sentence = lookup.sentence {
            SentenceView(sentence: sentence, mark: lookup.markInSentence)
                .font(.callout)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(meaning == nil ? "No context found" : "No context found. This is the most common meaning and may not fit.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func tabButton(_ tab: PopupTab) -> some View {
        Button { actions.select(tab) } label: {
            HStack(spacing: 4) {
                Text(tab.title).fontWeight(tab == self.tab ? .medium : .regular)
                Text(tab.keys).font(.caption2).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .background(tab == self.tab ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(tab == self.tab ? .primary : .secondary)
        .accessibilityAddTraits(tab == self.tab ? .isSelected : [])
    }
}

private extension Lookup {
    var hasFailed: Bool { if case .failed = answer { true } else { false } }
}

extension Meaning {
    /// Part of speech and IPA on one line, as far as they are known.
    var details: String {
        [partOfSpeech, ipa.isEmpty ? "" : "/\(ipa)/"].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

extension ExplanationFailure {
    /// One short line for the learner.
    func message(from provider: Provider) -> String {
        let name = provider.name
        return switch self {
        case .missingKey: "Add your \(name) key in Settings to see explanations."
        case .keyUnavailable: "Your \(name) key could not be read from the Keychain."
        case .invalidKey: "\(name) did not accept your key."
        case .outOfCredit: "Your \(name) account has no credit left."
        case .rateLimited: "Too many requests to \(name). Wait a moment, or until tomorrow if your daily limit is used up."
        case .modelUnavailable: "Your \(name) account cannot use this model. Choose another in Settings."
        case .refused: "\(name) declined to answer."
        case .unreachable: "\(name) could not be reached. Check your connection."
        case .timedOut: "\(name) took too long to answer."
        case .serviceError: "\(name) could not answer."
        case .unreadableAnswer: "\(name)'s answer could not be read."
        }
    }

    var isFixedInSettings: Bool { [.missingKey, .keyUnavailable, .invalidKey, .modelUnavailable].contains(self) }
}
