import AIClient
import AppKit
import LookupCore
import SelectionCapture
import Store

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let client: ChatClient
    private let earlyAccessibility: EarlyAccessibility
    private let popup: LookupPopup
    private let preferences: Preferences
    private let models: ModelSettings
    private let shortcut: LookupShortcut
    private let settings: SettingsWindow
    private let setup: SetupWindow
    private let vocabulary: Vocabulary
    private let history: LookupHistory
    private let library: LibraryWindow
    private var statusItem: NSStatusItem?

    private static let accessibilitySettings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

    private static let database = URL.applicationSupportDirectory.appending(path: "Smart Lookup/smart-lookup.sqlite")

    override init() {
        let preferences = Preferences(in: UserDefaults.standard)
        self.preferences = preferences
        earlyAccessibility = EarlyAccessibility { preferences.excludedApps }
        let models = ModelSettings(in: UserDefaults.standard)
        self.models = models
        client = ChatClient(choice: { await models.choice }) { try KeychainKey($0).read() }
        let store = SQLiteStore(at: Self.database)
        vocabulary = Vocabulary(store: store, explainer: client)
        history = LookupHistory(store: store)
        let engine = LookupEngine(capture: AccessibilityCapture(), explainer: client, history: history, vocabulary: vocabulary, preferences: preferences)
        let popup = LookupPopup(engine: engine, vocabulary: vocabulary, models: models)
        self.popup = popup
        shortcut = LookupShortcut(preferences: preferences) { popup.lookUp() }
        library = LibraryWindow(vocabulary: vocabulary, history: history)
        settings = SettingsWindow(client: client, models: models, preferences: preferences, shortcut: shortcut)
        setup = SetupWindow(client: client, models: models, preferences: preferences, shortcut: shortcut) { Self.openAccessibilitySettings() }
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.mainMenu = Self.mainMenu()
        popup.openAccessibilitySettings = { Self.openAccessibilitySettings() }
        popup.openSettings = { [weak self] in self?.openSettings() }

        earlyAccessibility.start()

        removeExpiredHistory()
        let daily = Timer(timeInterval: 86_400, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.removeExpiredHistory() }
        }
        RunLoop.main.add(daily, forMode: .common)

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "text.magnifyingglass", accessibilityDescription: "Smart Lookup")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        setup.showIfNeeded()
    }

    /// Rebuilt on every open so the permission state is current.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let shortcutTitle = shortcut.isWorking
            ? "Select a word, then press \(shortcut.name)" : shortcut.takenMessage
        menu.addItem(withTitle: shortcutTitle, action: nil, keyEquivalent: "")
        if !AXIsProcessTrusted() {
            menu.addItem(.separator())
            menu.addItem(withTitle: "Accessibility permission is off", action: nil, keyEquivalent: "")
            let open = menu.addItem(withTitle: "Open Accessibility Settings…", action: #selector(allowAccessibility), keyEquivalent: "")
            open.target = self
        }
        menu.addItem(.separator())
        setup.finishIfDone()
        if !preferences.isSetUp {
            menu.addItem(withTitle: "Finish Setting Up…", action: #selector(openSetup), keyEquivalent: "").target = self
        }
        menu.addItem(withTitle: "Vocabulary", action: #selector(openVocabulary), keyEquivalent: "").target = self
        menu.addItem(withTitle: "History", action: #selector(openHistory), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Quit Smart Lookup", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    private func removeExpiredHistory() {
        do { try history.removeExpired() } catch { Log.storage(error) }
    }

    @objc private func openVocabulary() {
        library.show(.vocabulary)
    }

    @objc private func openHistory() {
        library.show(.history)
    }

    @objc private func openSettings() {
        settings.show()
    }

    /// Never visible, because the app has no Dock icon, but Command+V and the other editing
    /// shortcuts in Settings work only through a main menu.
    private static func mainMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let menu = NSMenu()
        for submenu in [NSMenu(title: "Smart Lookup"), edit, window] {
            let item = NSMenuItem(title: submenu.title, action: nil, keyEquivalent: "")
            item.submenu = submenu
            menu.addItem(item)
        }
        return menu
    }

    @objc private func openSetup() {
        setup.show()
    }

    @objc private func allowAccessibility() {
        Self.openAccessibilitySettings()
    }

    private static func openAccessibilitySettings() {
        // Prompting adds Smart Lookup to the Accessibility list, so the learner only has to switch it on.
        // "AXTrustedCheckOptionPrompt" is the value of kAXTrustedCheckOptionPrompt.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        NSWorkspace.shared.open(accessibilitySettings)
    }
}
