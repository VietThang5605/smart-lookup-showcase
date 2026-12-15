import AppKit
import Carbon.HIToolbox

/// The last resort for apps that expose no text: presses Command+C for the learner, reads what was
/// copied, and puts the clipboard back as it was.
package enum CopiedSelection {
    /// A second copy must not take the first one's text for the learner's clipboard.
    private static let lock = NSLock()

    /// Nil when nothing was copied. Blocks, so call it off the main thread.
    static func read(from pid: pid_t) -> String? {
        lock.withLock {
            // The learner may still hold the shortcut's keys, which would turn Command+C into something else.
            let held: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]
            wait(upTo: 1) { CGEventSource.flagsState(.combinedSessionState).isDisjoint(with: held) }

            if IsSecureEventInputEnabled() { return nil }
            let pasteboard = NSPasteboard.general
            // Without a full copy of the clipboard it could not be put back.
            guard let saved = Clipboard(pasteboard) else { return nil }
            // Checked last, right before the keys are pressed: never during secure input, whoever holds
            // it, and never in an app the learner switched to meanwhile.
            guard !Task.isCancelled, !IsSecureEventInputEnabled(),
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return nil }
            let before = pasteboard.changeCount
            pressCommandC()
            guard wait(upTo: 0.6, until: { pasteboard.changeCount != before }) else {
                restoreLater(saved, after: before)
                return nil
            }
            defer { saved.restore(to: pasteboard) }
            // Apps clear the clipboard first and fill it a moment later.
            wait(upTo: 0.3) { pasteboard.string(forType: .string) != nil }
            return selectedText(on: pasteboard)
        }
    }

    /// A busy app can still copy after the lookup gave up. That must not cost the learner their clipboard.
    private static func restoreLater(_ saved: Clipboard, after count: Int) {
        Task.detached(priority: .utility) {
            let pasteboard = NSPasteboard.general
            for _ in 0..<30 {
                if pasteboard.changeCount != count {
                    // Let the app finish writing first.
                    try? await Task.sleep(for: .milliseconds(200))
                    return saved.restore(to: pasteboard)
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    /// The copied text, unless the app copied something that was not a text selection.
    package static func selectedText(on pasteboard: NSPasteboard) -> String? {
        // Finder copies the selected file.
        if pasteboard.types?.contains(.fileURL) == true { return nil }
        // VS Code and its relatives copy the whole line when nothing is selected, and say so.
        let emptySelectionMarker = #""isFromEmptySelection":true"#.data(using: .utf16LittleEndian)!
        if pasteboard.data(forType: .init("org.chromium.web-custom-data"))?.range(of: emptySelectionMarker) != nil { return nil }
        return pasteboard.string(forType: .string)
    }

    private static func pressCommandC() {
        let source = CGEventSource(stateID: .privateState)
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: isDown)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
    }

    @discardableResult
    private static func wait(upTo seconds: TimeInterval, until condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !condition() {
            if Date() >= end { return false }
            usleep(10_000)
        }
        return true
    }
}

/// Everything on the clipboard at one moment: every item in every format.
package struct Clipboard: Sendable {
    private let items: [[(type: NSPasteboard.PasteboardType, data: Data)]]

    /// Nil when something on the clipboard cannot be read, for example because macOS does not allow it.
    package init?(_ pasteboard: NSPasteboard) {
        guard let current = pasteboard.pasteboardItems else { return nil }
        items = current.map { item in item.types.map { ($0, item.data(forType: $0) ?? Data()) } }
        // A format without data is only a marker, but an item without any data could not be read.
        if items.contains(where: { $0.allSatisfy(\.data.isEmpty) }) { return nil }
    }

    package func restore(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.writeObjects(items.map { formats in
            let item = NSPasteboardItem()
            for format in formats { item.setData(format.data, forType: format.type) }
            return item
        })
    }
}
