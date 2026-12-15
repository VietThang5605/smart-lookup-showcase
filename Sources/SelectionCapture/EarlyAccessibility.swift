import AppKit
import ApplicationServices
import LookupCore

/// Asks Chromium and Electron apps for accessibility as soon as they come to the front, so that
/// their text is ready before the shortcut is pressed. Reads no text.
@MainActor
public final class EarlyAccessibility {
    private let excluded: () -> Set<String>
    private var observer: NSObjectProtocol?
    private var asking: Task<Void, Never>?

    /// `excluded` gives the bundle IDs of apps that must be left alone.
    public init(excluding excluded: @escaping () -> Set<String>) {
        self.excluded = excluded
    }

    public func start() {
        guard observer == nil else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.askFrontmostApp() }
        }
        askFrontmostApp()
    }

    private func askFrontmostApp() {
        asking?.cancel()
        asking = nil
        guard let target = Target.current(), target.kind != .native, !target.app.isExcluded(by: excluded()) else { return }
        asking = Task.detached(priority: .utility) { await Self.ask(target) }
    }

    /// Several times, because a request sent while the app is activating can be lost. A browser is
    /// asked for as long as it is in front, because AeroSpace switches its accessibility off.
    private nonisolated static func ask(_ target: Target) async {
        let app = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var round = 0
        while round < 3 || target.kind == .chromiumBrowser {
            try? await Task.sleep(for: .seconds(round == 0 ? 0.1 : round < 3 ? 0.6 : 1))
            if Task.isCancelled { return }
            if AXIsProcessTrusted() {
                target.kind.requestAccessibility(of: app, isFirst: round == 0)
                // Touching the tree makes the app start building it.
                if round < 3 { _ = attribute(app, kAXFocusedUIElementAttribute) }
            }
            round += 1
        }
    }
}
