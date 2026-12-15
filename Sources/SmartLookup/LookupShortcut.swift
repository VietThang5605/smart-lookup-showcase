import Carbon.HIToolbox
import LookupCore
import Observation

/// The global shortcut that starts a **Lookup**, which the learner can change.
@MainActor @Observable
final class LookupShortcut {
    static let standard = KeyCombination(keyCode: kVK_ANSI_D, modifiers: controlKey | optionKey)

    private(set) var combination: KeyCombination
    var name: String { combination.name }
    /// False when the shortcut is taken, so that pressing it does nothing.
    var isWorking: Bool { hotKey != nil }
    var takenMessage: String { Self.takenMessage(combination) }

    private static func takenMessage(_ combination: KeyCombination) -> String { "\(combination.name) is used by another app" }

    /// Called instead of starting a lookup while the learner records a new shortcut. The system keeps
    /// the current one from reaching the recorder.
    @ObservationIgnored var onPressWhileRecording: (() -> Void)?

    private var hotKey: HotKey?
    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private let action: () -> Void

    init(preferences: Preferences, action: @escaping () -> Void) {
        self.preferences = preferences
        self.action = action
        combination = preferences.shortcut ?? Self.standard
        // A clash with macOS is for the learner to see when changing it, not a reason to give up here.
        hotKey = HotKey(combination) { [weak self] in self?.press() }
    }

    private func press() {
        if let onPressWhileRecording { onPressWhileRecording() } else { action() }
    }

    /// Nil when it was changed. Otherwise says why not, and the old shortcut keeps working.
    func change(to new: KeyCombination) -> String? {
        if new == combination, isWorking { return nil }
        if let problem = new.problem { return problem }
        guard let hotKey = HotKey(new, action: { [weak self] in self?.press() }) else { return Self.takenMessage(new) }
        self.hotKey?.unregister()
        self.hotKey = hotKey
        combination = new
        preferences.shortcut = new == Self.standard ? nil : new
        return nil
    }
}

private extension HotKey {
    convenience init?(_ combination: KeyCombination, action: @escaping () -> Void) {
        guard !Self.isTaken(combination) else { return nil }
        self.init(keyCode: combination.keyCode, modifiers: combination.modifiers, action: action)
    }

    /// Whether another app holds the shortcut for itself alone. macOS does not tell when apps merely share one.
    static func isTaken(_ combination: KeyCombination) -> Bool {
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(combination.keyCode), UInt32(combination.modifiers), EventHotKeyID(signature: OSType(0x534C_4B54), id: 0), // "SLKT"
            GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref
        )
        if let ref { UnregisterEventHotKey(ref) }
        return status != noErr
    }
}

extension KeyCombination {
    private static let modifierNames = [(controlKey, "Control"), (optionKey, "Option"), (shiftKey, "Shift"), (cmdKey, "Command")]

    /// Why it cannot start a lookup. Nil when it can, as far as can be told without trying.
    var problem: String? {
        if modifiers & (controlKey | optionKey) == 0, !Self.functionKeys.contains(keyCode) {
            // Command with a letter would take Copy, Paste and the like away from every app.
            return "Use Control or Option together with another key."
        }
        if modifiers == controlKey, PopupTab.allCases.contains(where: { $0.keyCode == keyCode }) {
            return "\(name) switches tabs in the popup."
        }
        return isUsedByMacOS ? "\(name) is used by macOS." : nil
    }

    private var isUsedByMacOS: Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let shortcuts = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        return shortcuts.contains { shortcut in
            guard shortcut[kHISymbolicHotKeyEnabled] as? Bool == true, shortcut[kHISymbolicHotKeyCode] as? Int == keyCode,
                  let used = shortcut[kHISymbolicHotKeyModifiers] as? Int else { return false }
            let all = controlKey | optionKey | shiftKey | cmdKey
            // Function and arrow keys always carry the Fn flag; on other keys it makes another shortcut.
            let needsFn = used & ~all != 0
            return used & all == modifiers && (!needsFn || Self.functionKeys.contains(keyCode) || Self.arrowKeys.contains(keyCode))
        }
    }

    /// For example "Control+Option+D".
    var name: String {
        (Self.modifierNames.filter { modifiers & $0.0 != 0 }.map(\.1) + [keyName]).joined(separator: "+")
    }

    private var keyName: String {
        if let name = Self.keyNames[keyCode] { return name }
        // What the key types on the learner's keyboard, whatever input method is on.
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "Key \(keyCode)" }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0, length = 0, characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { bytes in
            UCKeyTranslate(
                bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0,
                UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, characters.count, &length, &characters
            )
        }
        let typed = String(utf16CodeUnits: characters, count: length).trimmingCharacters(in: .whitespacesAndNewlines)
        return status == noErr && !typed.isEmpty ? typed.uppercased() : "Key \(keyCode)"
    }

    private static let functionKeyCodes = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
        kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]
    private static let functionKeys = Set(functionKeyCodes)
    private static let arrowKeys: Set<Int> = [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow]
    private static let keyNames: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "Return", kVK_Tab: "Tab", kVK_Delete: "Delete", kVK_ForwardDelete: "Forward Delete",
        kVK_LeftArrow: "Left", kVK_RightArrow: "Right", kVK_UpArrow: "Up", kVK_DownArrow: "Down",
        kVK_Home: "Home", kVK_End: "End", kVK_PageUp: "Page Up", kVK_PageDown: "Page Down",
    ].merging(functionKeyCodes.enumerated().map { ($1, "F\($0 + 1)") }) { $1 }
}
