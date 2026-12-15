import AIClient
import AppKit
import LookupCore
import SwiftUI

/// Guides a new learner to a first **Lookup** that works.
@MainActor
final class SetupWindow {
    private let client: ChatClient
    private let models: ModelSettings
    private let preferences: Preferences
    private let shortcut: LookupShortcut
    private let openAccessibilitySettings: () -> Void
    private var window: NSWindow?

    init(
        client: ChatClient, models: ModelSettings, preferences: Preferences, shortcut: LookupShortcut, openAccessibilitySettings: @escaping () -> Void
    ) {
        self.client = client
        self.models = models
        self.preferences = preferences
        self.shortcut = shortcut
        self.openAccessibilitySettings = openAccessibilitySettings
    }

    /// Opens on every start until both steps are done once.
    func showIfNeeded() {
        finishIfDone()
        if !preferences.isSetUp { show() }
    }

    /// The steps can also be done outside this window. While it is open, it decides by itself.
    func finishIfDone() {
        if !preferences.isSetUp, window?.isVisible != true, !models.hasDoubtfulKey, SetupSteps.current(for: models.provider).areDone { preferences.isSetUp = true }
    }

    func show() {
        if window?.isVisible != true {
            let view = SetupView(
                client: client, models: models, preferences: preferences, shortcut: shortcut, openAccessibilitySettings: openAccessibilitySettings
            )
            window = .fixed(titled: "Welcome to Smart Lookup", showing: view)
        }
        NSApplication.shared.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

/// What a first lookup needs.
struct SetupSteps: Equatable {
    var isAccessibilityOn: Bool
    var hasKey: Bool

    var areDone: Bool { isAccessibilityOn && hasKey }

    static func current(for provider: Provider) -> SetupSteps {
        SetupSteps(isAccessibilityOn: AXIsProcessTrusted(), hasKey: KeychainKey(provider).isStored)
    }
}

struct SetupView: View {
    let client: ChatClient
    let models: ModelSettings
    let preferences: Preferences
    let shortcut: LookupShortcut
    let openAccessibilitySettings: () -> Void
    /// Read again every second, because the permission is given in another app.
    var readSteps: (Provider) -> SetupSteps = SetupSteps.current

    @State private var steps = SetupSteps(isAccessibilityOn: false, hasKey: false)

    var body: some View {
        Form {
            Section {
                step("1. Allow reading the text you select", isDone: steps.isAccessibilityOn)
                if !steps.isAccessibilityOn {
                    Text("Turn on Smart Lookup in System Settings › Privacy & Security › Accessibility. Your selection is read only when you press the shortcut.")
                        .foregroundStyle(.secondary)
                    Button("Open Accessibility Settings", action: openAccessibilitySettings)
                }
            }
            Section {
                step("2. Add a key for an AI provider", isDone: steps.hasKey)
                if !steps.hasKey {
                    Text("Explanations come from the provider you choose, through your own account there.").foregroundStyle(.secondary)
                    Link("Create a key on the \(models.provider.name) website", destination: models.provider.keyPage)
                }
                if models.hasDoubtfulKey {
                    Text("This step is done when **Test** says that the key works.").foregroundStyle(.secondary)
                }
                ModelRows(client: client, models: models)
            }
            Section {
                Text("3. Try it").font(.headline)
                Text(steps.areDone && shortcut.isWorking
                    ? "You are ready. Select a word in any app and press \(shortcut.name)."
                    : !shortcut.isWorking ? "Choose another shortcut first."
                    : "After both steps, select a word in any app and press \(shortcut.name).")
                    .foregroundStyle(steps.areDone ? .primary : .secondary)
                if !shortcut.isWorking { ShortcutRow(shortcut: shortcut) }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 600)
        .task {
            while !Task.isCancelled {
                var steps = readSteps(models.provider)
                if models.hasDoubtfulKey { steps.hasKey = false }
                self.steps = steps
                if steps.areDone, !preferences.isSetUp { preferences.isSetUp = true }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func step(_ title: String, isDone: Bool) -> some View {
        HStack {
            Text(title).font(.headline)
            Spacer()
            if isDone { Label("Done", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
        }
    }
}
