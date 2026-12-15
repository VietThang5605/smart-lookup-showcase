import Foundation
import Observation

/// How easy the English of an **Explanation** and an **Illustration** has to be, as a CEFR level.
public enum Level: String, Sendable, CaseIterable {
    case a2 = "A2", b1 = "B1", b2 = "B2", c1 = "C1"
}

/// A key with its modifiers, as Carbon numbers them.
public struct KeyCombination: Sendable, Equatable {
    public var keyCode: Int
    public var modifiers: Int

    public init(keyCode: Int, modifiers: Int) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
}

/// Where preferences are kept. `UserDefaults` outside tests.
public protocol PreferenceStorage: AnyObject {
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
}

extension UserDefaults: PreferenceStorage {}

/// What the learner can change about lookups. Every change is stored at once.
@MainActor @Observable
public final class Preferences {
    /// Password managers, where an accidental shortcut must be harmless.
    public static let passwordManagers: Set<String> = [
        "com.apple.Passwords", "com.apple.keychainaccess", "com.1password.1password", "com.agilebits.onepassword7",
        "com.bitwarden.desktop", "com.dashlane.dashlanephonefinal", "com.lastpass.lastpassmacdesktop", "org.keepassxc.keepassxc",
        "in.sinew.Enpass-Desktop", "in.sinew.Enpass-Desktop.App", "com.nordsec.nordpass", "me.proton.pass.electron",
        "com.hicknhacksoftware.MacPass", "com.keepersecurity.passwordmanager", "com.markmcguill.strongbox.mac",
        "com.SiberSystems.RoboForm",
    ]

    public var level: Level {
        didSet { storage.set(level.rawValue, forKey: "level") }
    }
    /// Nil when the learner has not changed it.
    public var shortcut: KeyCombination? {
        didSet { storage.set(shortcut.map { [$0.keyCode, $0.modifiers] }, forKey: "shortcut") }
    }
    /// Whether the learner has been through the first steps.
    public var isSetUp: Bool {
        didSet { storage.set(isSetUp, forKey: "isSetUp") }
    }
    /// The bundle IDs of apps that are never read.
    public var excludedApps: Set<String> { Self.passwordManagers.subtracting(removedDefaults).union(addedApps) }

    /// Kept apart from the built-in list, so that the list can grow without undoing the learner's changes.
    private var addedApps: Set<String> {
        didSet { storage.set(addedApps.sorted(), forKey: "excludedApps") }
    }
    private var removedDefaults: Set<String> {
        didSet { storage.set(removedDefaults.sorted(), forKey: "allowedApps") }
    }

    @ObservationIgnored private let storage: any PreferenceStorage

    public init(in storage: any PreferenceStorage) {
        self.storage = storage
        level = (storage.object(forKey: "level") as? String).flatMap(Level.init) ?? .b1
        let keys = storage.object(forKey: "shortcut") as? [Int] ?? []
        shortcut = keys.count == 2 ? KeyCombination(keyCode: keys[0], modifiers: keys[1]) : nil
        isSetUp = storage.object(forKey: "isSetUp") as? Bool ?? false
        addedApps = Set(storage.object(forKey: "excludedApps") as? [String] ?? [])
        removedDefaults = Set(storage.object(forKey: "allowedApps") as? [String] ?? [])
    }

    public func exclude(_ bundleID: String) {
        removedDefaults.remove(bundleID)
        addedApps.insert(bundleID)
    }

    /// Lets an excluded app be read again.
    public func allow(_ bundleID: String) {
        let covering = excludedApps.filter { SourceApp.bundleID($0, covers: bundleID) }
        addedApps.subtract(covering)
        removedDefaults.formUnion(covering.intersection(Self.passwordManagers))
    }
}
