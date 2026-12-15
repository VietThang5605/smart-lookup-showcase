import AIClient
import AppKit
import LookupCore
import SwiftUI

/// The Settings window, where the learner adapts the app.
@MainActor
final class SettingsWindow {
    private let client: ChatClient
    private let models: ModelSettings
    private let preferences: Preferences
    private let shortcut: LookupShortcut
    private var window: NSWindow?

    init(client: ChatClient, models: ModelSettings, preferences: Preferences, shortcut: LookupShortcut) {
        self.client = client
        self.models = models
        self.preferences = preferences
        self.shortcut = shortcut
    }

    func show() {
        if window?.isVisible != true {
            // A new view each time, so the Keychain is read again and no typed key is left behind.
            let view = SettingsView(client: client, models: models, preferences: preferences, shortcut: shortcut)
            window = .fixed(titled: "Smart Lookup Settings", showing: view)
        }
        NSApplication.shared.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

extension NSWindow {
    /// A window as large as its content.
    static func fixed(titled title: String, showing view: some View) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = title
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }
}

struct SettingsView: View {
    let client: ChatClient
    let models: ModelSettings
    @Bindable var preferences: Preferences
    let shortcut: LookupShortcut

    var body: some View {
        Form {
            Section {
                ShortcutRow(shortcut: shortcut)
                LaunchAtLoginRow()
            } footer: {
                footer("If another app reacts to the same shortcut, choose a different one. macOS does not always report it.")
            }
            Section {
                Picker("Explain in English of level", selection: $preferences.level) {
                    ForEach(Level.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            } footer: {
                footer("An expression you looked up at another level is explained again.")
            }
            Section {
                ModelRows(client: client, models: models)
            } footer: {
                footer("Keys are stored only in your macOS Keychain. Your selection and the sentences around it are sent to \(models.provider.name) when you press \(shortcut.name), with any saved entries that may have the same meaning. Saving an older lookup can send them again. Opening another tab sends the sentences with the explanation. Saving or testing the key sends a built-in sentence.")
            }
            ExcludedAppsSection(preferences: preferences)
        }
        .formStyle(.grouped)
        .frame(width: 500, height: 620)
    }

    private func footer(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private extension Level {
    var title: String {
        switch self {
        case .a2: "A2, elementary"
        case .b1: "B1, intermediate"
        case .b2: "B2, upper intermediate"
        case .c1: "C1, advanced"
        }
    }
}
