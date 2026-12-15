import AppKit
import Carbon.HIToolbox
import LookupCore
import SwiftUI

/// Shows the shortcut and records a new one.
struct ShortcutRow: View {
    let shortcut: LookupShortcut

    @State private var monitor: Any?
    @State private var problem: String?

    private var isRecording: Bool { monitor != nil }

    var body: some View {
        LabeledContent("Shortcut") {
            VStack(alignment: .trailing, spacing: 4) {
                HStack {
                    Text(isRecording ? "Press the new shortcut…" : shortcut.name)
                        .foregroundStyle(isRecording ? .secondary : .primary)
                    Button(isRecording ? "Cancel" : "Change…") { isRecording ? stop() : start() }
                    if shortcut.combination != LookupShortcut.standard, !isRecording {
                        Button("Reset") { problem = shortcut.change(to: LookupShortcut.standard) }
                    }
                }
                if let message = problem ?? (shortcut.isWorking ? nil : shortcut.takenMessage) {
                    Text(message).foregroundStyle(.red)
                }
            }
        }
        .onDisappear(perform: stop)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stop() }
    }

    private func start() {
        problem = nil
        // Pressing the current shortcut keeps it.
        shortcut.onPressWhileRecording = stop
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { record(event) }
            return nil
        }
    }

    private func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        shortcut.onPressWhileRecording = nil
    }

    private func record(_ event: NSEvent) {
        let flags = event.modifierFlags
        let pairs: [(NSEvent.ModifierFlags, Int)] = [(.control, controlKey), (.option, optionKey), (.shift, shiftKey), (.command, cmdKey)]
        let modifiers = pairs.reduce(0) { flags.contains($1.0) ? $0 | $1.1 : $0 }
        if Int(event.keyCode) == kVK_Escape, modifiers == 0 { return stop() }
        problem = shortcut.change(to: KeyCombination(keyCode: Int(event.keyCode), modifiers: modifiers))
        // After a problem, keep listening so that another one can be tried at once.
        if problem == nil { stop() }
    }
}
