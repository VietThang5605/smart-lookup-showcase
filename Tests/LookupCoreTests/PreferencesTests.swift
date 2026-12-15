import AIClient
import Foundation
import LookupCore
import Store
import Testing

/// Keeps preferences in memory, so tests leave nothing behind on the Mac.
final class FakePreferenceStorage: PreferenceStorage {
    private var values: [String: Any] = [:]
    func object(forKey key: String) -> Any? { values[key] }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
}

/// The app in front, which checks for exclusion as the real capture does.
final class FakeApp: SelectionCapturing {
    let app: SourceApp
    init(_ bundleID: String) { app = SourceApp(name: "Some App", bundleID: bundleID) }
    func captureSelection(excluding excluded: Set<String>) async -> CaptureResult {
        app.isExcluded(by: excluded)
            ? .excludedApp(app) : .captured(CapturedSelection(selection: "put", sourceApp: app))
    }
}

/// What the instructions of a request say.
func instructions(_ request: URLRequest?) throws -> String {
    String(decoding: try #require(request?.httpBody), as: UTF8.self)
}

@MainActor @Suite struct ExplanationLevel {
    let preferences = Preferences(in: FakePreferenceStorage())
    let database = temporaryDatabase()

    func lookUp(_ responses: Response...) async throws -> (lookup: Lookup, requests: [URLRequest]) {
        let store = SQLiteStore(at: database)
        let (engine, transport) = makeEngine(responses, capturing: noise, history: store, vocabulary: store, preferences: preferences)
        return (try #require(await updates { await engine.lookUp(onUpdate: $0) }.last?.lookup), transport.requests)
    }

    @Test func isB1UntilTheLearnerChangesIt() async throws {
        #expect(try instructions(await lookUp(.putUpWith).requests.first).contains("a CEFR B1 learner knows"))
        preferences.level = .b2
        #expect(try instructions(await lookUp(otherAnswer).requests.first).contains("a CEFR B2 learner knows"))
    }

    @Test func keepsAnswersOfAnotherLevelFromBeingReused() async throws {
        _ = try await lookUp(.putUpWith)
        preferences.level = .a2
        #expect(try await lookUp(otherAnswer).lookup.answer == .explained(other))
        #expect(try await lookUp().lookup.answer == .explained(other), "the new level is reused")
        preferences.level = .b1
        #expect(try await lookUp().lookup.answer == .explained(putUpWith), "and so is the old one")
    }

    @Test func appliesToTheIllustration() async throws {
        preferences.level = .a2
        let (engine, transport) = makeEngine([.putUpWith, .stream("A scene.")], capturing: noise, preferences: preferences)
        let lookup = try #require(await updates { await engine.lookUp(onUpdate: $0) }.last?.lookup)
        // The level of the lookup counts, not a later change.
        preferences.level = .c1
        await engine.open(.illustration, of: lookup) { _ in }
        #expect(try instructions(transport.requests.last).contains("CEFR A2 learner knows"))
    }
}

@MainActor @Suite struct ExcludedApps {
    let preferences = Preferences(in: FakePreferenceStorage())

    func lookUp(in bundleID: String) async -> (outcome: LookupOutcome?, requests: Int) {
        let transport = FakeTransport([.putUpWith])
        let client = ChatClient(transport: transport) { _ in "sk-test" }, store = SQLiteStore(at: temporaryDatabase())
        let engine = LookupEngine(capture: FakeApp(bundleID), explainer: client, history: LookupHistory(store: store),
                                  vocabulary: Vocabulary(store: store, explainer: client), preferences: preferences)
        return (await updates { await engine.lookUp(onUpdate: $0) }.last, transport.requests.count)
    }

    @Test func includePasswordManagersByDefault() async {
        for id in ["com.1password.1password", "com.bitwarden.desktop", "com.apple.Passwords", "COM.APPLE.keychainaccess"] {
            let (outcome, requests) = await lookUp(in: id)
            #expect(outcome == .excludedApp(SourceApp(name: "Some App", bundleID: id)))
            #expect(requests == 0)
        }
        #expect(await lookUp(in: "com.apple.Preview").outcome?.lookup != nil)
    }

    @Test func includeTheAppsInsideThem() async {
        let menuBar = "com.apple.Passwords.MenuBarExtra"
        #expect(await lookUp(in: menuBar).requests == 0)
        #expect(await lookUp(in: "com.apple.PasswordsOfAnotherKind").requests == 1)
        preferences.allow("com.apple.Passwords")
        #expect(await lookUp(in: menuBar).requests == 1)
    }

    @Test func areReadAgainOnceRemovedWhateverElseIsOnTheList() async {
        // The list has both this one and "in.sinew.Enpass-Desktop".
        preferences.allow("in.sinew.Enpass-Desktop.App")
        #expect(await lookUp(in: "in.sinew.Enpass-Desktop.App").requests == 1)
    }

    @Test func canBeAddedAndRemoved() async {
        preferences.exclude("com.example.bank")
        preferences.allow("com.bitwarden.desktop")
        #expect(await lookUp(in: "com.example.bank").requests == 0)
        #expect(await lookUp(in: "com.bitwarden.desktop").requests == 1)
        preferences.allow("com.example.bank")
        preferences.exclude("com.bitwarden.desktop")
        #expect(await lookUp(in: "com.example.bank").requests == 1)
        #expect(await lookUp(in: "com.bitwarden.desktop").requests == 0)
    }
}

@MainActor @Suite struct PreferencesAfterARestart {
    @Test func areTheSame() {
        let storage = FakePreferenceStorage()
        let before = Preferences(in: storage)
        #expect(before.shortcut == nil && !before.isSetUp)
        before.level = .c1
        before.shortcut = KeyCombination(keyCode: 2, modifiers: 4096)
        before.isSetUp = true
        before.exclude("com.example.bank")
        before.allow("com.bitwarden.desktop")

        let after = Preferences(in: storage)
        #expect(after.level == .c1)
        #expect(after.shortcut == KeyCombination(keyCode: 2, modifiers: 4096))
        #expect(after.isSetUp)
        #expect(after.excludedApps == before.excludedApps)
        #expect(after.excludedApps.contains("com.example.bank") && !after.excludedApps.contains("com.bitwarden.desktop"))
    }
}
