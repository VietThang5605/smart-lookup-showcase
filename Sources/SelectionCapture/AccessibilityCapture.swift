import AppKit
import ApplicationServices
import LookupCore

/// Reads the **Selection** and its passage from the frontmost app through Accessibility, and only
/// when that fails by copying it.
public struct AccessibilityCapture: SelectionCapturing {
    public init() {}

    public func captureSelection(excluding excluded: Set<String>) async -> CaptureResult {
        guard AXIsProcessTrusted() else { return .accessibilityNotGranted }
        guard let target = await MainActor.run(body: Target.current) else { return .nothingSelected }
        if target.app.isExcluded(by: excluded) { return .excludedApp(target.app) }
        let reading = Task.detached(priority: .userInitiated) { Reader(target).read() }
        // A newer lookup or a closed popup must also stop a copy that has not started.
        return await withTaskCancellationHandler { await reading.value } onCancel: { reading.cancel() }
    }
}

/// What is known about the frontmost app when the shortcut is pressed.
struct Target: Sendable {
    var pid: pid_t
    var app: SourceApp
    var kind: AppKind
    /// Mouse position in Accessibility coordinates: origin at the top left of the primary screen.
    var mouse: CGPoint
    /// Height of the primary screen, to turn Accessibility coordinates into AppKit ones.
    var primaryHeight: CGFloat

    @MainActor static func current() -> Target? {
        guard let running = NSWorkspace.shared.frontmostApplication,
              running.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        let height = NSScreen.screens.first?.frame.height ?? 0
        let mouse = NSEvent.mouseLocation
        return Target(
            pid: running.processIdentifier,
            app: SourceApp(name: running.localizedName ?? "Unknown app", bundleID: running.bundleIdentifier),
            kind: AppKind(running),
            mouse: CGPoint(x: mouse.x, y: height - mouse.y),
            primaryHeight: height
        )
    }
}

/// How an app has to be asked for its text.
enum AppKind: Sendable {
    /// Answers without being asked to prepare.
    case native
    /// Built with Electron, such as Claude, Antigravity, Notion and VS Code.
    case electron
    /// A browser built on Chromium, such as Helium.
    case chromiumBrowser

    private static let browsers: Set<String> = [
        "net.imput.helium", "com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac", "org.chromium.Chromium",
    ]

    init(_ app: NSRunningApplication) {
        let electron = app.bundleURL?.appending(path: "Contents/Frameworks/Electron Framework.framework")
        if let id = app.bundleIdentifier, Self.browsers.contains(id) {
            self = .chromiumBrowser
        } else if let electron, FileManager.default.fileExists(atPath: electron.path(percentEncoded: false)) {
            self = .electron
        } else {
            self = .native
        }
    }

    /// How long the text may take to appear. Chromium builds its accessibility tree when first asked.
    /// AeroSpace empties a browser's tree for about 2 s when the mouse button is released.
    var patience: TimeInterval {
        switch self {
        case .native: 1.5
        case .electron: 2.5
        case .chromiumBrowser: 4.5
        }
    }

    /// Chromium and Electron apps expose their text only after being asked.
    func requestAccessibility(of app: AXUIElement, isFirst: Bool) {
        switch self {
        case .native: break
        case .electron:
            // Every time, because a request sent while the app is activating can be lost.
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        case .chromiumBrowser:
            // Only when it is off, because each request starts a wait of about 2 s again. When a busy
            // browser does not say, asking once has to do.
            let name = "AXEnhancedUserInterface"
            if attribute(app, name) as? Bool ?? !isFirst { break }
            AXUIElementSetAttributeValue(app, name as CFString, kCFBooleanTrue)
        }
    }

    /// A browser always has its text once the tree is there, so copying is never needed.
    var mayBeCopiedFrom: Bool { self != .chromiumBrowser }

    /// Only native apps show pages whose lines were broken to fit.
    var lineBreaks: Passage.LineBreaks { self == .native ? .wrapLines : .separateBlocks }
}
