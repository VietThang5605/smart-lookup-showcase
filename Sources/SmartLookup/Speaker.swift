import AVFoundation

/// Reads an **Expression** aloud with a voice built into macOS, only when the learner asks.
@MainActor
final class Speaker {
    private let synthesizer = AVSpeechSynthesizer()

    /// American English, like the IPA. The best quality the learner has installed.
    private static func voice() -> AVSpeechSynthesisVoice? {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language == "en-US" && $0.quality != .default }
            .max { $0.quality.rawValue < $1.quality.rawValue }
            ?? AVSpeechSynthesisVoice(language: "en-US")
    }

    func say(_ expression: String) {
        synthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: expression)
        utterance.voice = Self.voice()
        // A little slower than normal speech.
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.9
        synthesizer.speak(utterance)
    }
}
