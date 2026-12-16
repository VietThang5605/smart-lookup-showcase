import SwiftUI

/// The one action the learner most likely wants. Keeps its color in the popup, which is never the
/// key window, where the system's own prominent button turns gray.
struct MainButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? AnyShapeStyle(.white) : AnyShapeStyle(.tertiary))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(isEnabled ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary), in: RoundedRectangle(cornerRadius: 6))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 6))
    }
}

/// A sentence the learner met, with the **Expression** standing out.
struct SentenceView: View {
    let sentence: String
    let mark: Range<String.Index>?

    private var text: AttributedString {
        guard let mark else { return AttributedString(sentence) }
        var marked = AttributedString(sentence[mark])
        marked.foregroundColor = .primary
        marked.inlinePresentationIntent = .stronglyEmphasized
        return AttributedString(sentence[..<mark.lowerBound]) + marked + AttributedString(sentence[mark.upperBound...])
    }

    var body: some View {
        Text(text)
            .foregroundStyle(.secondary)
            .padding(.leading, 10)
            .overlay(alignment: .leading) {
                Capsule().fill(Color.accentColor.opacity(0.6)).frame(width: 3)
            }
    }
}

struct SpeakButton: View {
    let speak: () -> Void

    var body: some View {
        Button(action: speak) { Image(systemName: "speaker.wave.2") }
            .buttonStyle(.borderless)
            .help("Hear it")
            .accessibilityLabel("Hear it")
    }
}
